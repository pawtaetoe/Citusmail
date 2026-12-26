// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:convert';

import 'package:mail_appsync/mail_appsync.dart';
import 'package:mail_protocol/mail_protocol.dart' show ConnectionSecurity;
import 'package:mail_store/mail_store.dart';

/// What applying the merged state changed on this device.
final class AppliedChanges {
  int added = 0;
  int removed = 0;

  /// Records this device can't use (an account or folder it doesn't
  /// have). They are kept and passed on, never lost.
  int skipped = 0;

  /// The synced preferences ([SyncedPreferences]) that changed here, so
  /// the settings shown can be read again.
  final preferences = <String>{};

  /// Whether an account was added or removed here, so the list of
  /// accounts shown can be read again.
  bool accounts = false;

  bool get any => added + removed > 0;

  @override
  String toString() => 'AppliedChanges(+$added -$removed ~$skipped)';
}

/// Turns this device's app data into sync records and back.
///
/// Accounts and folders are named by email address and folder name, since
/// local ids differ between devices. Times are kept exactly, so applying
/// another device's data never makes it look newer than it is.
final class AppDataSnapshotter {
  AppDataSnapshotter(this._store, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final MailStore _store;

  /// Tells a snooze that came back on another device from one cancelled
  /// there (see [RecordKind.snooze]).
  final DateTime Function() _clock;

  String get device => _store.appDataSync.deviceId;

  /// Everything this device knows: its live data, its removals, and the
  /// last merged state of all devices (which also holds data it can't
  /// apply itself).
  Map<String, SyncRecord> localRecords() {
    final records = _LocalRecords();
    _addMergedState(records);
    final me = device;
    _addBlocks(records, me);
    _addImageSenders(records, me);
    _addScreener(records, me);
    _addSnoozes(records, me);
    _addSignOffs(records, me);
    _addSignOffDefaults(records, me);
    for (final account in _store.accounts.all()) {
      _addAccount(records, me, account);
      _addUnsubscriptions(records, me, account);
      _addFolderRules(records, me, account);
    }
    _addPreferences(records, me);
    _addRemovals(records);
    return records.byKey;
  }

  void _addMergedState(_LocalRecords records) {
    for (final json in _store.appDataSync.mergedState().values) {
      try {
        records.put(SyncRecord.fromJson(jsonDecode(json)));
      } on FormatException {
        // A damaged cache entry: other devices still have it.
      }
    }
  }

  void _addBlocks(_LocalRecords records, String me) {
    for (final b in _store.blocks.all()) {
      records.add(
        AppDataKeys.block(b.kind, b.value),
        (key) => SyncRecord(
          key: key,
          kind: RecordKind.block,
          changedAt: b.since.millisecondsSinceEpoch,
          device: me,
          data: {'kind': b.kind.name, 'value': b.value},
        ),
      );
    }
  }

  void _addImageSenders(_LocalRecords records, String me) {
    for (final s in _store.imageSenders.all()) {
      records.add(
        AppDataKeys.imageSender(s.address),
        (key) => SyncRecord(
          key: key,
          kind: RecordKind.imageSender,
          changedAt: s.since.millisecondsSinceEpoch,
          device: me,
          data: {'address': s.address},
        ),
      );
    }
  }

  void _addScreener(_LocalRecords records, String me) {
    for (final s in _store.screener.all()) {
      records.add(
        AppDataKeys.screener(s.kind, s.value),
        (key) => SyncRecord(
          key: key,
          kind: RecordKind.screener,
          changedAt: s.since.millisecondsSinceEpoch,
          device: me,
          data: {
            'kind': s.kind.name,
            'value': s.value,
            'decision': s.decision.storageName,
          },
        ),
      );
    }
  }

  void _addSnoozes(_LocalRecords records, String me) {
    for (final z in _store.snoozes.all()) {
      records.add(
        AppDataKeys.snooze(z.messageId),
        (key) => SyncRecord(
          key: key,
          kind: RecordKind.snooze,
          changedAt: z.changedAt.millisecondsSinceEpoch,
          device: me,
          data: {
            'messageId': z.messageId,
            'until': z.until.millisecondsSinceEpoch,
          },
        ),
      );
    }
  }

  void _addSignOffs(_LocalRecords records, String me) {
    for (final s in _store.signOffs.all()) {
      records.add(
        AppDataKeys.signOff(s.id),
        (key) => SyncRecord(
          key: key,
          kind: RecordKind.signOff,
          changedAt: s.changedAt.millisecondsSinceEpoch,
          device: me,
          data: s.toJson(),
        ),
      );
    }
  }

  void _addSignOffDefaults(_LocalRecords records, String me) {
    for (final MapEntry(key: email, value: d)
        in _store.signOffs.allDefaults().entries) {
      if (_account(email) == null) continue; // an account removed here
      records.add(
        AppDataKeys.signOffDefaults(email),
        (key) => SyncRecord(
          key: key,
          kind: RecordKind.signOffDefaults,
          changedAt: d.changedAt.millisecondsSinceEpoch,
          device: me,
          data: {'account': email, ...d.toJson()},
        ),
      );
    }
  }

  void _addAccount(_LocalRecords records, String me, Account account) {
    records.add(
      AppDataKeys.account(account.email),
      (key) => _accountRecord(key, account, me),
    );
  }

  void _addUnsubscriptions(_LocalRecords records, String me, Account account) {
    for (final u in _store.unsubscriptions.forAccount(account.id)) {
      records.add(
        AppDataKeys.unsubscribe(account.email, u.listKey),
        (key) => SyncRecord(
          key: key,
          kind: RecordKind.unsubscribe,
          changedAt: u.at.millisecondsSinceEpoch,
          device: me,
          data: {
            'account': account.email.toLowerCase(),
            'listKey': u.listKey,
            'listName': u.listName,
            'how': u.kind.name,
          },
        ),
      );
    }
  }

  void _addFolderRules(_LocalRecords records, String me, Account account) {
    for (final r in _store.folderRules.forAccount(account.id)) {
      final folder = _store.mailboxes.byId(r.mailboxId);
      if (folder == null) continue;
      records.add(
        AppDataKeys.folderRule(
          account.email,
          folder.encodedName,
          r.field,
          r.value,
        ),
        (key) => SyncRecord(
          key: key,
          kind: RecordKind.folderRule,
          changedAt: r.createdAt.millisecondsSinceEpoch,
          device: me,
          data: {
            'account': account.email.toLowerCase(),
            'folder': folder.encodedName,
            'field': r.field.name,
            'value': r.value,
            'appliesFrom': r.appliesFrom.millisecondsSinceEpoch,
          },
        ),
      );
    }
  }

  void _addPreferences(_LocalRecords records, String me) {
    for (final p in SyncedPreferences(_store.database).entries()) {
      records.add(
        p.key,
        (key) => SyncRecord(
          key: key,
          kind: RecordKind.preference,
          changedAt: p.changedAt.millisecondsSinceEpoch,
          device: me,
          data: p.data,
        ),
      );
    }
  }

  void _addRemovals(_LocalRecords records) {
    for (final t in _store.appDataSync.tombstones()) {
      final kind = RecordKind.values.where((k) => k.name == t.kind).firstOrNull;
      if (kind == null) continue;
      records.add(
        t.key,
        (key) => SyncRecord(
          key: key,
          kind: kind,
          changedAt: t.deletedAt.millisecondsSinceEpoch,
          device: t.device,
          deleted: true,
        ),
      );
    }
  }

  /// An account's settings, never its secrets (see [SyncedAccount]). Its
  /// time is when it was added, kept when it came from another device, so
  /// a removal there after that wins on every device.
  static SyncRecord _accountRecord(
    String key,
    Account account,
    String device,
  ) => SyncRecord(
    key: key,
    kind: RecordKind.account,
    changedAt: account.createdAt.millisecondsSinceEpoch,
    device: device,
    data: SyncedAccount(
      email: account.email,
      displayName: account.displayName,
      username: account.username,
      imap: _server(account.imap),
      smtp: _server(account.smtp),
      order: account.sortOrder,
      oauthProvider: account.oauthProvider,
    ).toJson(),
  );

  static SyncedServer _server(ServerSettings s) =>
      SyncedServer(host: s.host, port: s.port, security: s.security.name);

  static ServerSettings _settings(SyncedServer s) => ServerSettings(
    host: s.host,
    port: s.port,
    security: ConnectionSecurity.values.byName(s.security),
  );

  /// Makes this device's data match [merged], and remembers [merged].
  AppliedChanges apply(Map<String, SyncRecord> merged) =>
      _store.transaction(() {
        final changes = AppliedChanges();
        // Accounts first: other records are for one.
        final (accounts, others) = (
          merged.values.where((r) => r.kind == RecordKind.account),
          merged.values.where((r) => r.kind != RecordKind.account),
        );
        for (final record in accounts.followedBy(others)) {
          try {
            _apply(record, changes);
          } on ArgumentError {
            changes.skipped++; // data this device can't hold
          } on FormatException {
            changes.skipped++;
          }
        }
        _store.appDataSync.replaceMergedState({
          for (final r in merged.values) r.key: jsonEncode(r.toJson()),
        });
        return changes;
      });

  void _apply(SyncRecord r, AppliedChanges changes) {
    final at = DateTime.fromMillisecondsSinceEpoch(r.changedAt, isUtc: true);
    switch (r.kind) {
      case RecordKind.block:
        _applyBlock(r, at, changes);
      case RecordKind.imageSender:
        _applyImageSender(r, at, changes);
      case RecordKind.screener:
        _applyScreener(r, at, changes);
      case RecordKind.snooze:
        _applySnooze(r, at, changes);
      case RecordKind.unsubscribe:
        _applyUnsubscribe(r, at, changes);
      case RecordKind.account:
        _applyAccount(r, at, changes);
      case RecordKind.signOff:
        _applySignOff(r, at, changes);
      case RecordKind.signOffDefaults:
        _applySignOffDefaults(r, at, changes);
      case RecordKind.preference:
        _applyPreference(r, at, changes);
      case RecordKind.folderRule:
        _applyFolderRule(r, at, changes);
    }
  }

  void _applyBlock(SyncRecord r, DateTime at, AppliedChanges changes) {
    final (kind, value) = _blockOf(r);
    final existing = _store.blocks.all().where(
      (b) => b.kind == kind && b.value == value,
    );
    if (r.deleted) {
      for (final b in existing.toList()) {
        _store.blocks.unblock(b.id, at: at, device: r.device);
        changes.removed++;
      }
    } else if (existing.isEmpty) {
      _store.blocks.block(kind, value, now: at);
      changes.added++;
    }
  }

  void _applyImageSender(SyncRecord r, DateTime at, AppliedChanges changes) {
    final address = r.deleted ? _keyPart(r.key, 0) : _text(r, 'address');
    final existing = _store.imageSenders.all().where(
      (s) => s.address == address,
    );
    if (r.deleted) {
      for (final s in existing.toList()) {
        _store.imageSenders.remove(s.id, at: at, device: r.device);
        changes.removed++;
      }
    } else if (existing.isEmpty) {
      _store.imageSenders.allow(address, now: at);
      changes.added++;
    }
  }

  void _applyScreener(SyncRecord r, DateTime at, AppliedChanges changes) {
    final kind = ScreenerKind.values.byName(
      r.deleted ? _keyPart(r.key, 0) : _text(r, 'kind'),
    );
    final value = r.deleted ? _keyPart(r.key, 1) : _text(r, 'value');
    final existing = _store.screener.find(kind, value);
    if (r.deleted) {
      if (existing != null) {
        _store.screener.remove(existing.id, at: at, device: r.device);
        changes.removed++;
      }
    } else {
      final decision = ScreenerDecision.fromStorage(_text(r, 'decision'));
      // A decision changed on another device after this one's.
      if (existing == null ||
          (existing.decision != decision &&
              existing.since.millisecondsSinceEpoch < r.changedAt)) {
        _store.screener.decide(kind, value, decision, now: at);
        changes.added++;
      }
    }
  }

  // An ended snooze is a removal: cancelled, or back at its time.
  void _applySnooze(SyncRecord r, DateTime at, AppliedChanges changes) {
    final messageId = r.deleted ? _keyPart(r.key, 0) : _text(r, 'messageId');
    final existing = _store.snoozes.find(messageId);
    if (r.deleted) {
      if (existing == null ||
          existing.changedAt.millisecondsSinceEpoch > r.changedAt) {
        return; // snoozed again here since
      }
      if (existing.until.isAfter(_clock())) {
        _store.snoozes.cancel(messageId, at: at, device: r.device);
      } else {
        _store.snoozes.wokeElsewhere(existing, at: at, device: r.device);
      }
      changes.removed++;
    } else if (existing == null ||
        existing.changedAt.millisecondsSinceEpoch < r.changedAt) {
      final until = r.data['until'];
      if (until is! int) throw const FormatException('missing until');
      _store.snoozes.restore(
        Snooze(
          messageId: messageId,
          until: DateTime.fromMillisecondsSinceEpoch(until, isUtc: true),
          changedAt: at,
        ),
      );
      changes.added++;
    }
  }

  void _applyUnsubscribe(SyncRecord r, DateTime at, AppliedChanges changes) {
    final email = r.deleted ? _keyPart(r.key, 0) : _text(r, 'account');
    final listKey = r.deleted ? _keyPart(r.key, 1) : _text(r, 'listKey');
    final account = _account(email);
    if (account == null) {
      changes.skipped++;
      return;
    }
    final existing = _store.unsubscriptions.find(account.id, listKey);
    if (r.deleted) {
      if (existing != null) {
        _store.unsubscriptions.remove(existing.id, at: at, device: r.device);
        changes.removed++;
      }
    } else if (existing == null ||
        existing.at.millisecondsSinceEpoch < r.changedAt) {
      _store.unsubscriptions.record(
        accountId: account.id,
        listKey: listKey,
        listName: _text(r, 'listName'),
        kind: UnsubscribeKind.values.byName(_text(r, 'how')),
        now: at,
      );
      changes.added++;
    }
  }

  /// An account from another device is added waiting for sign-in here.
  /// A removal there takes away only such an account, never one the user
  /// signed in to on this device: that one is theirs to remove.
  void _applyAccount(SyncRecord r, DateTime at, AppliedChanges changes) {
    final email = _keyPart(r.key, 0);
    final existing = _account(email);
    if (r.deleted) {
      if (existing == null) return;
      if (!existing.needsSignIn ||
          existing.createdAt.millisecondsSinceEpoch > r.changedAt) {
        changes.skipped++;
        return;
      }
      _store.accounts.removeAndRecord(existing, at: at, device: r.device);
      changes.removed++;
      changes.accounts = true;
      return;
    }
    if (existing != null) return;
    final synced = SyncedAccount.fromJson(r.data);
    if (synced.email.toLowerCase() != email) {
      throw const FormatException('account does not match its key');
    }
    _store.accounts.addFromSync(
      NewAccount(
        email: synced.email,
        displayName: synced.displayName,
        username: synced.username,
        imap: _settings(synced.imap),
        smtp: _settings(synced.smtp),
        oauthProvider: synced.oauthProvider,
      ),
      createdAt: at,
    );
    changes.added++;
    changes.accounts = true;
  }

  void _applySignOff(SyncRecord r, DateTime at, AppliedChanges changes) {
    final id = r.deleted ? _keyPart(r.key, 0) : _text(r, 'id');
    final existing = _store.signOffs.byId(id);
    if (r.deleted) {
      // Kept if it was changed here after it was removed there.
      if (existing != null &&
          existing.changedAt.millisecondsSinceEpoch <= r.changedAt) {
        _store.signOffs.remove(id, at: at, device: r.device);
        changes.removed++;
      }
      return;
    }
    if (existing != null &&
        existing.changedAt.millisecondsSinceEpoch >= r.changedAt) {
      return;
    }
    final signOff = SignOff.fromJson(r.data);
    if (signOff == null || signOff.id != id) {
      throw const FormatException('malformed sign-off');
    }
    // The record's time, exactly: never newer than the change.
    _store.signOffs.restore(signOff.copyWith(changedAt: at));
    changes.added++;
  }

  void _applySignOffDefaults(
    SyncRecord r,
    DateTime at,
    AppliedChanges changes,
  ) {
    if (r.deleted) return; // defaults are changed, never removed
    final account = _account(_text(r, 'account'));
    if (account == null) {
      changes.skipped++;
      return;
    }
    final existing = _store.signOffs.defaultsFor(account.email);
    if (existing.changedAt.millisecondsSinceEpoch >= r.changedAt) return;
    final defaults = SignOffDefaults.fromJson(r.data);
    _store.signOffs.setDefaults(
      account.email,
      SignOffDefaults(
        newMail: defaults.newMail,
        repliesSameAsNew: defaults.repliesSameAsNew,
        replies: defaults.replies,
        changedAt: at,
      ),
    );
    changes.added++;
  }

  // Throws ArgumentError for one this version doesn't sync: skipped.
  void _applyPreference(SyncRecord r, DateTime at, AppliedChanges changes) {
    if (SyncedPreferences(_store.database)
        .apply(r.key, r.data, deleted: r.deleted, at: at, device: r.device)) {
      changes.preferences.add(_keyPart(r.key, 0));
      r.deleted ? changes.removed++ : changes.added++;
    }
  }

  void _applyFolderRule(SyncRecord r, DateTime at, AppliedChanges changes) {
    final email = r.deleted ? _keyPart(r.key, 0) : _text(r, 'account');
    final folderName = r.deleted ? _keyPart(r.key, 1) : _text(r, 'folder');
    final field = RuleField.values.byName(
      r.deleted ? _keyPart(r.key, 2) : _text(r, 'field'),
    );
    final value = r.deleted ? _keyPart(r.key, 3) : _text(r, 'value');
    final account = _account(email);
    final folder = account == null
        ? null
        : _store.mailboxes
              .forAccount(account.id)
              .where((m) => m.encodedName == folderName)
              .firstOrNull;
    if (account == null || folder == null) {
      changes.skipped++;
      return;
    }
    final existing = _store.folderRules
        .forMailbox(folder.id)
        .where((x) => x.field == field && x.value == value);
    if (r.deleted) {
      for (final rule in existing.toList()) {
        _store.folderRules.remove(rule.id, at: at, device: r.device);
        changes.removed++;
      }
    } else if (existing.isEmpty) {
      final from = r.data['appliesFrom'];
      _store.folderRules.add(
        accountId: account.id,
        mailboxId: folder.id,
        field: field,
        value: value,
        now: at,
        appliesFrom: from is int
            ? DateTime.fromMillisecondsSinceEpoch(from, isUtc: true)
            : null,
      );
      changes.added++;
    }
  }

  (BlockKind, String) _blockOf(SyncRecord r) => r.deleted
      ? (BlockKind.values.byName(_keyPart(r.key, 0)), _keyPart(r.key, 1))
      : (BlockKind.values.byName(_text(r, 'kind')), _text(r, 'value'));

  Account? _account(String email) => _store.accounts
      .all()
      .where((a) => a.email.toLowerCase() == email.toLowerCase())
      .firstOrNull;

  static String _text(SyncRecord r, String name) {
    final value = r.data[name];
    if (value is! String) throw FormatException('missing $name');
    return value;
  }

  /// Part [index] of a key (`kind:["a","b"]`): what a deletion knows.
  static String _keyPart(String key, int index) {
    final colon = key.indexOf(':');
    final parts = colon < 0 ? null : jsonDecode(key.substring(colon + 1));
    if (parts is! List || index >= parts.length || parts[index] is! String) {
      throw FormatException('malformed key $key');
    }
    return parts[index] as String;
  }
}

// The records collected so far, the newer one kept for each key.
final class _LocalRecords {
  final byKey = <String, SyncRecord>{};

  void put(SyncRecord record) {
    final current = byKey[record.key];
    byKey[record.key] = current == null
        ? record
        : SyncRecord.newer(current, record);
  }

  // A record with a longer key can't be sent: it stays on this device.
  void add(String key, SyncRecord Function(String key) record) {
    if (key.length <= SyncRecord.maxKeyLength) put(record(key));
  }
}
