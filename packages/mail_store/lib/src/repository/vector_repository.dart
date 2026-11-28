// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:typed_data';

import 'package:mail_protocol/mail_protocol.dart';

import '../database/mail_database.dart';

/// What an email's vector is made from: the sender's name, the subject,
/// and the start of the body when it is downloaded, else the preview.
final class VectorText {
  const VectorText({
    required this.id,
    required this.receivedAt,
    required this.senderName,
    required this.subject,
    required this.text,
    required this.fromBody,
  });

  final MessageId id;
  final DateTime receivedAt;
  final String? senderName;
  final String subject;

  /// The start of the body ([fromBody]), or the preview.
  final String text;
  final bool fromBody;
}

/// One email's vector, to store.
typedef NewVector = ({
  MessageId id,
  String model,
  bool fromBody,
  Int8List vector,
});

/// A vector the user's corrections keep: what they said of an email
/// ([label]: -1 "not a ...", +1 "list again"), its sender's domain and
/// its vector.
typedef LearnedVector = ({int label, String? domain, Int8List vector});

/// Where [VectorRepository.pending] goes on: below this email, newest
/// first.
typedef VectorCursor = ({DateTime receivedAt, MessageId id});

/// The emails' vectors (see package:mail_embed), in the encrypted store
/// only: made on the device, never sent anywhere, deleted with the email.
final class VectorRepository {
  VectorRepository(this._db);

  final MailDatabase _db;

  /// How much of the body is read: what the embedding reads of 128
  /// pieces, with room to spare.
  static const bodyChars = 1024;

  static const _text =
      'm.id, m.received_at, m.from_name, m.subject, m.snippet, '
      'CASE WHEN b.message_id IS NULL THEN NULL '
      'ELSE (SELECT substr(s.body, 1, $bodyChars) FROM message_search s '
      'WHERE s.rowid = m.id) END AS body';

  static const _join =
      'FROM messages m '
      'LEFT JOIN message_bodies b ON b.message_id = m.id '
      'LEFT JOIN message_vectors v ON v.message_id = m.id';

  /// Not made with [model] yet, or made from the preview and the body
  /// is here now.
  static const _needed =
      '(v.message_id IS NULL OR v.model != ? '
      'OR (v.from_body = 0 AND b.message_id IS NOT NULL))';

  /// Up to [limit] emails whose vector is missing (or made by another
  /// model, or from the preview while the body is here now), newest
  /// first, below [after] when given.
  List<VectorText> pending({
    required String model,
    int limit = 50,
    VectorCursor? after,
  }) {
    final rows = _db.select(
      'SELECT $_text $_join WHERE $_needed '
      '${after == null ? '' : 'AND (m.received_at < ? OR (m.received_at = ? AND m.id < ?)) '}'
      'ORDER BY m.received_at DESC, m.id DESC LIMIT ?',
      [
        model,
        if (after != null) ...[
          after.receivedAt.toUtc().millisecondsSinceEpoch,
          after.receivedAt.toUtc().millisecondsSinceEpoch,
          after.id.value,
        ],
        limit,
      ],
    );
    return [for (final r in rows) _textOf(r)];
  }

  /// How many emails [pending] would give, all together.
  int pendingCount({required String model}) =>
      _db
              .select('SELECT count(*) $_join WHERE $_needed', [model])
              .first
              .columnAt(0)
          as int;

  /// What the vectors of [ids] are made from (those that exist).
  List<VectorText> texts(Iterable<MessageId> ids) {
    final list = ids.toList();
    if (list.isEmpty) return const [];
    final out = <VectorText>[];
    for (var i = 0; i < list.length; i += 500) {
      final part = list.sublist(
        i,
        i + 500 > list.length ? list.length : i + 500,
      );
      out.addAll([
        for (final r in _db.select(
          'SELECT $_text $_join WHERE m.id IN (${_marks(part.length)})',
          [for (final id in part) id.value],
        ))
          _textOf(r),
      ]);
    }
    return out;
  }

  static VectorText _textOf(Map<String, Object?> r) {
    final body = r['body'] as String?;
    final fromBody = body != null && body.trim().isNotEmpty;
    return VectorText(
      id: MessageId(r['id']! as int),
      receivedAt: DateTime.fromMillisecondsSinceEpoch(
        r['received_at']! as int,
        isUtc: true,
      ),
      senderName: r['from_name'] as String?,
      subject: r['subject'] as String? ?? '',
      text: fromBody ? body : (r['snippet'] as String? ?? ''),
      fromBody: fromBody,
    );
  }

  /// Stores [vectors] in one transaction. An email gone meanwhile is
  /// skipped; a vector made from the body is not replaced by one made
  /// from the preview with the same model.
  void save(List<NewVector> vectors) {
    if (vectors.isEmpty) return;
    _db.transaction(() {
      for (final v in vectors) {
        _db.execute(
          'INSERT INTO message_vectors (message_id, model, from_body, vector) '
          'SELECT ?, ?, ?, ? WHERE EXISTS (SELECT 1 FROM messages WHERE id = ?) '
          'ON CONFLICT (message_id) DO UPDATE SET model = excluded.model, '
          'from_body = excluded.from_body, vector = excluded.vector '
          'WHERE NOT (message_vectors.from_body = 1 AND excluded.from_body = 0 '
          'AND message_vectors.model = excluded.model)',
          [
            v.id.value,
            v.model,
            v.fromBody ? 1 : 0,
            _blob(v.vector),
            v.id.value,
          ],
        );
      }
    });
  }

  /// The vectors of [ids] made with [model] (those that have one).
  Map<MessageId, Int8List> of(
    Iterable<MessageId> ids, {
    required String model,
  }) {
    final list = ids.toSet().toList();
    final out = <MessageId, Int8List>{};
    for (var i = 0; i < list.length; i += 500) {
      final part = list.sublist(
        i,
        i + 500 > list.length ? list.length : i + 500,
      );
      for (final r in _db.select(
        'SELECT message_id, vector FROM message_vectors '
        'WHERE model = ? AND message_id IN (${_marks(part.length)})',
        [model, for (final id in part) id.value],
      )) {
        out[MessageId(r['message_id']! as int)] = _int8(r['vector']);
      }
    }
    return out;
  }

  /// How many emails have a vector made with [model].
  int count({required String model}) =>
      _db
              .select('SELECT count(*) FROM message_vectors WHERE model = ?', [
                model,
              ])
              .first
              .columnAt(0)
          as int;

  // ---------------------------------------------------------- corrections

  /// Keeps the vectors of [emails] (their ids and senders' domains) for
  /// what the user said of them ([label]) about [kind]: copied from their
  /// stored vectors now, or filled in once they have one.
  void learn(
    String kind,
    int label,
    Iterable<({MessageId id, String? domain})> emails,
  ) => _db.transaction(() {
    for (final e in emails) {
      _db.execute(
        'INSERT INTO learned_vectors (kind, label, domain, message_id, model, vector) '
        'SELECT ?, ?, ?, ?, v.model, v.vector FROM (SELECT 1) '
        'LEFT JOIN message_vectors v ON v.message_id = ?',
        [kind, label, e.domain, e.id.value, e.id.value],
      );
    }
  });

  /// Takes back [learn] for [ids] (Undo): one kept vector each.
  void unlearn(String kind, int label, Iterable<MessageId> ids) =>
      _db.transaction(() {
        for (final id in ids) {
          _db.execute(
            'DELETE FROM learned_vectors WHERE id = (SELECT id FROM learned_vectors '
            'WHERE kind = ? AND label = ? AND message_id = ? ORDER BY id DESC LIMIT 1)',
            [kind, label, id.value],
          );
        }
      });

  /// Marks [kind] as corrected before vectors were kept: those
  /// corrections live only in the older form.
  void markLearnedBefore(String kind) {
    if (learnedBefore(kind)) return;
    _db.execute('INSERT INTO learned_vectors (kind, label) VALUES (?, 0)', [
      kind,
    ]);
  }

  /// Whether [kind] was corrected before vectors were kept.
  bool learnedBefore(String kind) => _db.select(
    'SELECT 1 FROM learned_vectors WHERE kind = ? AND label = 0 LIMIT 1',
    [kind],
  ).isNotEmpty;

  /// Whether anything was kept for [kind] (vectors or the mark).
  bool hasLearned(String kind) => _db.select(
    'SELECT 1 FROM learned_vectors WHERE kind = ? LIMIT 1',
    [kind],
  ).isNotEmpty;

  /// The vectors kept for [kind] made with [model], with what the user
  /// said of each; [missing] counts those still without a vector (their
  /// email not embedded yet, or by another model).
  ({List<LearnedVector> vectors, int missing}) learned(
    String kind, {
    required String model,
  }) {
    final vectors = <LearnedVector>[];
    var missing = 0;
    for (final r in _db.select(
      'SELECT l.label, l.domain, '
      'CASE WHEN l.model = ?1 THEN l.vector '
      'WHEN v.model = ?1 THEN v.vector END AS vector '
      'FROM learned_vectors l LEFT JOIN message_vectors v ON v.message_id = l.message_id '
      'WHERE l.kind = ?2 AND l.label != 0',
      [model, kind],
    )) {
      final blob = r['vector'];
      if (blob == null) {
        missing++;
        continue;
      }
      vectors.add((
        label: r['label']! as int,
        domain: r['domain'] as String?,
        vector: _int8(blob),
      ));
    }
    return (vectors: vectors, missing: missing);
  }

  /// Forgets every kept vector ("Forget what it learned").
  void forgetLearned() => _db.execute('DELETE FROM learned_vectors');

  static String _marks(int n) => List.filled(n, '?').join(', ');

  static Uint8List _blob(Int8List v) =>
      Uint8List.view(v.buffer, v.offsetInBytes, v.length);

  static Int8List _int8(Object? blob) {
    final b = blob! as Uint8List;
    return Int8List.view(b.buffer, b.offsetInBytes, b.length);
  }
}
