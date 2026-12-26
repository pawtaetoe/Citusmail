// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:typed_data';

import 'package:mail_protocol/mail_protocol.dart';

import '../chunks.dart';
import '../database/mail_database.dart';
import 'message_sql.dart';
import 'search_words_repository.dart';
import 'section_sql.dart';

/// Takes and puts back the snapshots behind undo (see
/// [MessageRepository.snapshot]).
final class MessageSnapshotRepository {
  MessageSnapshotRepository(this._db, this._words);

  static const defaultBodyBytes = 4 << 20;

  final MailDatabase _db;
  final SearchWordsRepository _words;

  MessageSnapshot snapshot(
    List<MessageId> messageIds, {
    required int bodyBytes,
  }) {
    final ids = [for (final id in messageIds) id.value];
    List<Map<String, Object?>> rows(
      String table,
      String key,
      List<int> keys, [
      String columns = '*',
    ]) => [
      for (final chunk in chunks(keys, maxBoundValues))
        for (final row in _db.select(
          'SELECT $columns FROM $table WHERE $key IN (${MessageSql.placeholders(chunk.length)})',
          chunk,
        ))
          {for (final column in row.keys) column: row[column]},
    ];
    final sizes = {
      for (final row in rows(
        'message_bodies',
        'message_id',
        ids,
        'message_id, length(raw) AS size',
      ))
        row['message_id'] as int: row['size'] as int,
    };
    final kept = <int>[];
    var used = 0;
    for (final id in ids) {
      final size = sizes[id];
      if (size == null || used + size > bodyBytes) continue;
      kept.add(id);
      used += size;
    }
    // The indexed body text goes with the body.
    final search = rows(
      'message_search',
      'rowid',
      ids,
      'rowid AS id, subject, participants',
    );
    final bodyText = {
      for (final row in rows(
        'message_search',
        'rowid',
        kept,
        'rowid AS id, body',
      ))
        row['id'] as int: row['body'],
    };
    for (final row in search) {
      row['body'] = bodyText[row['id']] ?? '';
    }
    return MessageSnapshot._(
      messages: rows('messages', 'id', ids),
      addresses: rows('message_addresses', 'message_id', ids),
      headers: rows('message_headers', 'message_id', ids),
      bodies: rows('message_bodies', 'message_id', kept),
      search: search,
      bodiesLeftOut: sizes.length - kept.length,
    );
  }

  Map<MessageId, MessageId> restore(
    MessageSnapshot snapshot,
  ) => _db.transaction(() {
    final newIds = <int, int>{};
    if (snapshot.messages.isEmpty) return const {};
    // Which folders still exist, which UIDs are back already, and which
    // ids are taken.
    List<int> found(String sql, List<Object?> before, List<int> keys) => [
      for (final chunk in chunks(keys, maxBoundValues))
        for (final r in _db.select(
          '$sql (${MessageSql.placeholders(chunk.length)})',
          [...before, ...chunk],
        ))
          r.columnAt(0) as int,
    ];
    final uidsByMailbox = <int, List<int>>{};
    for (final row in snapshot.messages) {
      uidsByMailbox
          .putIfAbsent(row['mailbox_id']! as int, () => [])
          .add(row['uid']! as int);
    }
    final folders = found(
      'SELECT id FROM mailboxes WHERE id IN',
      const [],
      uidsByMailbox.keys.toList(),
    ).toSet();
    final present = <(int, int)>{
      for (final MapEntry(key: mailboxId, value: uids) in uidsByMailbox.entries)
        for (final uid in found(
          'SELECT uid FROM messages WHERE mailbox_id = ? AND uid IN',
          [mailboxId],
          uids,
        ))
          (mailboxId, uid),
    };
    final taken = found('SELECT id FROM messages WHERE id IN', const [], [
      for (final row in snapshot.messages) row['id']! as int,
    ]).toSet();
    // Back with their own ids (one prepared statement), or, rarely, with
    // a new one when theirs was taken meanwhile.
    final columns = snapshot.messages.first.keys.toList();
    final sameIds = <Map<String, Object?>>[];
    for (final row in snapshot.messages) {
      final oldId = row['id']! as int;
      final mailboxId = row['mailbox_id']! as int;
      if (!folders.contains(mailboxId) ||
          present.contains((mailboxId, row['uid']! as int))) {
        continue;
      }
      if (taken.contains(oldId)) {
        final without = [
          for (final c in row.keys)
            if (c != 'id') c,
        ];
        _db.execute(
          'INSERT INTO messages (${without.join(', ')}) VALUES (${MessageSql.placeholders(without.length)})',
          [for (final c in without) row[c]],
        );
        newIds[oldId] = _db.lastInsertRowId;
      } else {
        sameIds.add(row);
        newIds[oldId] = oldId;
      }
    }
    _db.executeMany(
      'INSERT INTO messages (${columns.join(', ')}) VALUES (${MessageSql.placeholders(columns.length)})',
      [
        for (final row in sameIds) [for (final c in columns) row[c]],
      ],
    );
    _db.executeMany(
      'INSERT OR IGNORE INTO message_references (message_id, ref) VALUES (?, ?)',
      [
        for (final row in snapshot.messages)
          if (newIds[row['id']] case final id?)
            for (final ref in {
              ...((row['thread_references'] as String?) ?? '').split(' '),
            })
              if (ref.isNotEmpty) [id, ref],
      ],
    );
    void copy(String table, List<Map<String, Object?>> rows) {
      if (rows.isEmpty) return;
      final columns = rows.first.keys.toList();
      _db.executeMany(
        'INSERT OR REPLACE INTO $table (${columns.join(', ')}) VALUES (${MessageSql.placeholders(columns.length)})',
        [
          for (final row in rows)
            if (newIds[row['message_id']] case final id?)
              [for (final c in columns) c == 'message_id' ? id : row[c]],
        ],
      );
    }

    copy('message_addresses', snapshot.addresses);
    copy('message_headers', snapshot.headers);
    copy('message_bodies', snapshot.bodies);
    final search = [
      for (final row in snapshot.search)
        if (newIds[row['id']] case final id?)
          [id, row['subject'], row['participants'], row['body']],
    ];
    for (final chunk in chunks(search, maxBoundValues)) {
      _db.execute(
        'DELETE FROM message_search WHERE rowid IN (${MessageSql.placeholders(chunk.length)})',
        [for (final row in chunk) row.first],
      );
    }
    _db.executeMany(
      'INSERT INTO message_search (rowid, subject, participants, body) VALUES (?, ?, ?, ?)',
      search,
    );
    _words.addNew();
    SectionSql.refreshIds(_db, [for (final id in newIds.values) MessageId(id)]);
    return {
      for (final MapEntry(key: old, value: now) in newIds.entries)
        MessageId(old): MessageId(now),
    };
  });
}

/// Stored rows of some messages, kept briefly so a move or delete can be
/// undone (see [MessageRepository.snapshot]). Lives in memory only.
final class MessageSnapshot {
  const MessageSnapshot._({
    required this.messages,
    required this.addresses,
    required this.headers,
    required this.bodies,
    required this.search,
    required this.bodiesLeftOut,
  });

  final List<Map<String, Object?>> messages;
  final List<Map<String, Object?>> addresses;
  final List<Map<String, Object?>> headers;

  /// The downloaded bodies that fit the snapshot's size limit.
  final List<Map<String, Object?>> bodies;
  final List<Map<String, Object?>> search;

  /// How many downloaded bodies did not fit: those messages come back
  /// without one, and are downloaded again when opened.
  final int bodiesLeftOut;

  bool get isEmpty => messages.isEmpty;

  /// Bytes of the downloaded bodies kept.
  int get bodyBytes => bodies.fold(
    0,
    (sum, row) => sum + ((row['raw'] as Uint8List?)?.length ?? 0),
  );

  /// Several snapshots as one: a removal done in steps keeps one per
  /// step, and is undone as a whole.
  factory MessageSnapshot.join(Iterable<MessageSnapshot> parts) {
    final list = parts.toList(growable: false);
    if (list.length == 1) return list.single;
    return MessageSnapshot._(
      messages: [for (final p in list) ...p.messages],
      addresses: [for (final p in list) ...p.addresses],
      headers: [for (final p in list) ...p.headers],
      bodies: [for (final p in list) ...p.bodies],
      search: [for (final p in list) ...p.search],
      bodiesLeftOut: list.fold(0, (sum, p) => sum + p.bodiesLeftOut),
    );
  }

  /// This snapshot in parts of at most [size] messages, in order, each
  /// with its own messages' addresses, headers, body and search text: to
  /// put thousands of messages back a part at a time.
  List<MessageSnapshot> split(int size) {
    if (size < 1) throw ArgumentError.value(size, 'size');
    if (messages.length <= size) return [this];
    final part = <int, int>{
      for (final (i, row) in messages.indexed) row['id']! as int: i ~/ size,
    };
    final count = (messages.length + size - 1) ~/ size;
    List<List<Map<String, Object?>>> byPart(
      List<Map<String, Object?>> rows,
      String key,
    ) {
      final parts = [for (var i = 0; i < count; i++) <Map<String, Object?>>[]];
      for (final row in rows) {
        if (part[row[key]] case final i?) parts[i].add(row);
      }
      return parts;
    }

    final addresses = byPart(this.addresses, 'message_id');
    final headers = byPart(this.headers, 'message_id');
    final bodies = byPart(this.bodies, 'message_id');
    final search = byPart(this.search, 'id');
    return [
      for (var i = 0; i < count; i++)
        MessageSnapshot._(
          messages: messages.sublist(
            i * size,
            (i + 1) * size > messages.length ? messages.length : (i + 1) * size,
          ),
          addresses: addresses[i],
          headers: headers[i],
          bodies: bodies[i],
          search: search[i],
          // Counted once, with the first part.
          bodiesLeftOut: i == 0 ? bodiesLeftOut : 0,
        ),
    ];
  }
}
