// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:math';
import 'dart:typed_data';

import 'package:mail_protocol/mail_protocol.dart';
import 'package:sqlite3/sqlite3.dart';

import '../chunks.dart';
import '../database/mail_database.dart';
import '../model/outbox.dart';
import 'setting.dart';
import 'settings_repository.dart';

/// The queue of actions waiting to reach the server, replayed in order.
final class OutboxRepository {
  OutboxRepository(this._db);

  final MailDatabase _db;

  static const _columns =
      'id, account_id, action, data, state, attempts, last_error, created_at, not_before';

  /// Longest stored error text.
  static const _maxErrorLength = 500;

  /// The id the next entry gets. SQLite would give the highest one again
  /// once its entry is gone, while a replay or an Undo may still hold it.
  /// Starts above any id SQLite chose for an earlier version.
  static const _nextId = IntSetting('outbox.nextId', fallback: 1000000);

  /// Takes the next id, for good. In the transaction that uses it.
  int _takeId() {
    final settings = SettingsRepository(_db);
    final highest =
        _db.select('SELECT coalesce(max(id), 0) FROM outbox').first.columnAt(0)
            as int;
    final id = max(_nextId.read(settings), highest + 1);
    _nextId.write(settings, id + 1);
    return id;
  }

  /// Queues [action]. With [notBefore], it is not replayed before then
  /// (used to let the user undo a send).
  OutboxEntry enqueue(
    AccountId accountId,
    OutboxAction action, {
    Uint8List? data,
    DateTime? notBefore,
  }) {
    final needsData = action is AppendAction || action is SendAction;
    if (notBefore != null && notBefore.isBefore(DateTime(2000))) {
      throw ArgumentError.value(notBefore, 'notBefore');
    }
    if (needsData != (data != null)) {
      throw ArgumentError(
        needsData
            ? 'this action needs message data'
            : 'this action takes no data',
      );
    }
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    return _db.transaction(() {
      final id = _takeId();
      _db.execute(
        'INSERT INTO outbox (id, account_id, action, data, created_at, not_before) VALUES (?, ?, ?, ?, ?, ?)',
        [
          id,
          accountId.value,
          action.encode(),
          data,
          now,
          notBefore?.toUtc().millisecondsSinceEpoch ?? 0,
        ],
      );
      return _byId(id)!;
    });
  }

  /// Cancels the entries [ids] together, but only if none of them has been
  /// tried or is due within [margin] (so a replay cannot be starting on
  /// it). All or nothing; returns whether they were cancelled.
  bool cancel(
    List<int> ids, {
    DateTime? now,
    Duration margin = const Duration(seconds: 1),
  }) => _db.transaction(() {
    final limit = (now ?? DateTime.now())
        .toUtc()
        .add(margin)
        .millisecondsSinceEpoch;
    for (final id in ids) {
      final rows = _db.select(
        'SELECT 1 FROM outbox WHERE id = ? AND state = ? AND attempts = 0 AND not_before > ?',
        [id, OutboxState.pending.name, limit],
      );
      if (rows.isEmpty) return false;
    }
    _db.executeMany('DELETE FROM outbox WHERE id = ?', [
      for (final id in ids) [id],
    ]);
    return true;
  });

  /// Sets when the pending entries [ids] may be replayed (null: at once),
  /// e.g. held while an action done in steps adds to them, and released
  /// when it is done.
  void reschedule(Iterable<int> ids, DateTime? notBefore) {
    final list = ids.toList(growable: false);
    if (list.isEmpty) return;
    if (notBefore != null && notBefore.isBefore(DateTime(2000))) {
      throw ArgumentError.value(notBefore, 'notBefore');
    }
    final at = notBefore?.toUtc().millisecondsSinceEpoch ?? 0;
    _db.transaction(() {
      for (final chunk in chunks(list, maxBoundValues)) {
        _db.execute(
          'UPDATE outbox SET not_before = ? WHERE state = ? '
          'AND id IN (${List.filled(chunk.length, '?').join(', ')})',
          [at, OutboxState.pending.name, ...chunk],
        );
      }
    });
  }

  /// Removes an entry that has given up (the user chose to discard it).
  bool discardFailed(int id) {
    _db.execute('DELETE FROM outbox WHERE id = ? AND state = ?', [
      id,
      OutboxState.failed.name,
    ]);
    return _db.updatedRows > 0;
  }

  /// Removes a send the SMTP server accepted (the user gave up on its copy
  /// in Sent). Returns whether [id] was one.
  bool dismissSent(int id) => _db.transaction(() {
    switch (_byId(id)?.action) {
      case SendAction(smtpAccepted: true):
        complete(id);
        return true;
      default:
        return false;
    }
  });

  /// Puts back an entry the user removed (Undo), under its old id when
  /// that is still free. Returns it, or null if its account is gone.
  OutboxEntry? restore(OutboxEntry entry) => _db.transaction(() {
    final idFree = _byIdRow(entry.id) == null;
    _db.execute(
      'INSERT INTO outbox ($_columns) SELECT ?, ?, ?, ?, ?, ?, ?, ?, ? '
      'WHERE EXISTS (SELECT 1 FROM accounts WHERE id = ?)',
      [
        idFree ? entry.id : _takeId(),
        entry.accountId.value,
        entry.action.encode(),
        entry.data,
        entry.state.name,
        entry.attempts,
        entry.lastError,
        entry.createdAt.millisecondsSinceEpoch,
        entry.notBefore.millisecondsSinceEpoch,
        entry.accountId.value,
      ],
    );
    return _db.updatedRows == 0 ? null : _byId(_db.lastInsertRowId);
  });

  /// Every queued send of every account, oldest first (for the Outbox).
  List<OutboxEntry> sends() => _db
      .select('SELECT $_columns FROM outbox ORDER BY id')
      .map(_tryFromRow)
      .nonNulls
      .where((e) => e.action is SendAction)
      .toList(growable: false);

  /// The entry [id], if it is still queued.
  OutboxEntry? byId(int id) => _byId(id);

  /// Those of the entries [ids] still queued (and readable).
  List<OutboxEntry> byIds(Iterable<int> ids) {
    final list = ids.toSet().toList(growable: false);
    if (list.isEmpty) return const [];
    return _db
        .select(
          'SELECT $_columns FROM outbox WHERE id IN '
          '(${List.filled(list.length, '?').join(', ')})',
          list,
        )
        .map(_tryFromRow)
        .nonNulls
        .toList(growable: false);
  }

  /// Pending entries of an account whose retry time has come, oldest
  /// first. An entry that cannot be read is marked failed and skipped, so
  /// one corrupted entry never blocks the queue.
  List<OutboxEntry> due(AccountId accountId, {DateTime? now}) {
    final at = (now ?? DateTime.now()).toUtc().millisecondsSinceEpoch;
    final rows = _db.select(
      'SELECT $_columns FROM outbox WHERE account_id = ? AND state = ? AND not_before <= ? ORDER BY id',
      [accountId.value, OutboxState.pending.name, at],
    );
    final result = <OutboxEntry>[];
    for (final row in rows) {
      final entry = _tryFromRow(row);
      if (entry == null) {
        markFailed(row['id'] as int, 'unreadable action');
      } else {
        result.add(entry);
      }
    }
    return result;
  }

  /// Pending entries of an account that were tried and wait for their
  /// retry time, oldest first.
  List<OutboxEntry> putOff(AccountId accountId, {DateTime? now}) => _db
      .select(
        'SELECT $_columns FROM outbox WHERE account_id = ? AND state = ? AND attempts > 0 AND not_before > ? ORDER BY id',
        [
          accountId.value,
          OutboxState.pending.name,
          (now ?? DateTime.now()).toUtc().millisecondsSinceEpoch,
        ],
      )
      .map(_tryFromRow)
      .nonNulls
      .toList(growable: false);

  /// Every entry of an account (pending and failed), oldest first.
  List<OutboxEntry> all(AccountId accountId) => _db
      .select('SELECT $_columns FROM outbox WHERE account_id = ? ORDER BY id', [
        accountId.value,
      ])
      .map(_tryFromRow)
      .whereType<OutboxEntry>()
      .toList(growable: false);

  /// Replaces the action of an entry (e.g. to record that SMTP accepted a
  /// message) without changing its place in the queue.
  void updateAction(int id, OutboxAction action) => _db.execute(
    'UPDATE outbox SET action = ? WHERE id = ?',
    [action.encode(), id],
  );

  /// Claims the send [id] until [until] if it is due at [now], so no other
  /// engine or process sends it meanwhile. Counts as a try, so it can't be
  /// cancelled either. Returns the entry as it was before, or null if it
  /// is not to be sent now (gone, sent, failed, claimed by another).
  OutboxEntry? claimSend(
    int id, {
    required DateTime now,
    required DateTime until,
  }) => _db.transaction(() {
    final entry = _byId(id);
    if (entry == null ||
        entry.state != OutboxState.pending ||
        entry.notBefore.isAfter(now)) {
      return null;
    }
    if (entry.action case SendAction(smtpAccepted: false)) {
      _db.execute(
        'UPDATE outbox SET attempts = attempts + 1, not_before = ? WHERE id = ?',
        [until.toUtc().millisecondsSinceEpoch, id],
      );
      return entry;
    }
    return null;
  });

  /// Extends the claim on [id] that lasts until [held]. False if it was
  /// lost: it ran out and another engine claimed the send, or it is gone.
  bool renewClaim(int id, {required DateTime held, required DateTime until}) {
    _db.execute(
      'UPDATE outbox SET not_before = ? WHERE id = ? AND state = ? AND not_before = ?',
      [
        until.toUtc().millisecondsSinceEpoch,
        id,
        OutboxState.pending.name,
        held.toUtc().millisecondsSinceEpoch,
      ],
    );
    return _db.updatedRows > 0;
  }

  /// Ends the claim that lasts until [held]: the entry is as it was
  /// [before], not tried. False if the claim was lost.
  bool releaseClaim(OutboxEntry before, {required DateTime held}) {
    _db.execute(
      'UPDATE outbox SET attempts = ?, not_before = ? WHERE id = ? AND state = ? AND not_before = ?',
      [
        before.attempts,
        before.notBefore.millisecondsSinceEpoch,
        before.id,
        OutboxState.pending.name,
        held.toUtc().millisecondsSinceEpoch,
      ],
    );
    return _db.updatedRows > 0;
  }

  /// Records that the SMTP server accepted the claimed send, and ends the
  /// claim: only the copy in Sent is left to do. Also when the claim was
  /// lost, for it must never be sent again. Returns the action as it is now.
  SendAction acceptClaimed(OutboxEntry before) => _db.transaction(() {
    final current = _byId(before.id);
    // Gone (its account was removed).
    if (current == null ||
        current.accountId != before.accountId ||
        current.createdAt != before.createdAt) {
      return (before.action as SendAction).markAccepted();
    }
    final accepted = (current.action as SendAction).markAccepted();
    _db.execute(
      'UPDATE outbox SET action = ?, attempts = ?, not_before = ? WHERE id = ?',
      [
        accepted.encode(),
        before.attempts,
        before.notBefore.millisecondsSinceEpoch,
        before.id,
      ],
    );
    return accepted;
  });

  /// The server has the change: remove the entry.
  void complete(int id) => _db.execute('DELETE FROM outbox WHERE id = ?', [id]);

  /// A temporary problem (offline, timeout): try again after [retryAt].
  void retryLater(int id, String error, DateTime retryAt) => _db.execute(
    'UPDATE outbox SET attempts = attempts + 1, last_error = ?, not_before = ? WHERE id = ?',
    [_shorten(error), retryAt.toUtc().millisecondsSinceEpoch, id],
  );

  /// A permanent problem: stop retrying and show it to the user.
  void markFailed(int id, String error) => _db.execute(
    'UPDATE outbox SET state = ?, attempts = attempts + 1, last_error = ? WHERE id = ?',
    [OutboxState.failed.name, _shorten(error), id],
  );

  /// Put a failed entry back in the queue (the user chose "retry").
  void retryFailed(int id) => _db.execute(
    'UPDATE outbox SET state = ?, not_before = 0 WHERE id = ? AND state = ?',
    [OutboxState.pending.name, id, OutboxState.failed.name],
  );

  int pendingCount(AccountId accountId) =>
      _db
              .select(
                'SELECT count(*) FROM outbox WHERE account_id = ? AND state = ?',
                [accountId.value, OutboxState.pending.name],
              )
              .first
              .columnAt(0)
          as int;

  /// How many changes of every account wait to reach their servers: the
  /// pending entries that are due by [now] or were tried already (a
  /// message scheduled with "Send later", or still in its undo delay,
  /// is not one yet).
  int waitingCount({DateTime? now}) =>
      _db
              .select(
                'SELECT count(*) FROM outbox WHERE state = ? '
                'AND (not_before <= ? OR attempts > 0)',
                [
                  OutboxState.pending.name,
                  (now ?? DateTime.now()).toUtc().millisecondsSinceEpoch,
                ],
              )
              .first
              .columnAt(0)
          as int;

  OutboxEntry? _byId(int id) {
    final row = _byIdRow(id);
    return row == null ? null : _tryFromRow(row);
  }

  Row? _byIdRow(int id) =>
      _db.select('SELECT $_columns FROM outbox WHERE id = ?', [id]).firstOrNull;

  static String _shorten(String text) =>
      text.length > _maxErrorLength ? text.substring(0, _maxErrorLength) : text;

  static OutboxEntry? _tryFromRow(Row row) {
    final OutboxAction action;
    try {
      action = OutboxAction.decode(row['action'] as String);
    } on FormatException {
      return null;
    }
    return OutboxEntry(
      id: row['id'] as int,
      accountId: AccountId(row['account_id'] as int),
      action: action,
      data: row['data'] as Uint8List?,
      state: OutboxState.values.byName(row['state'] as String),
      attempts: row['attempts'] as int,
      lastError: row['last_error'] as String?,
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        row['created_at'] as int,
        isUtc: true,
      ),
      notBefore: DateTime.fromMillisecondsSinceEpoch(
        row['not_before'] as int,
        isUtc: true,
      ),
    );
  }
}
