// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:mail_appsync/mail_appsync.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';

import '../folder_rules.dart';
import 'snapshotter.dart';

/// Where the sync code comes from (the system keychain, or the UI isolate
/// asking it). Null when sync is off.
abstract interface class SyncCodeProvider {
  Future<String?> syncCode();
}

/// The last exchange, as kept in the store for the settings screen.
final class AppDataSyncStatus {
  const AppDataSyncStatus({
    required this.at,
    required this.devices,
    required this.unreadable,
    this.problem,
  });

  final DateTime at;

  /// Devices whose data was read (this one included).
  final int devices;
  final int unreadable;

  /// Why the last try failed (it then says when it failed).
  final String? problem;
}

/// What one exchange did.
final class AppDataSyncReport {
  AppDataSyncReport({
    required this.devices,
    required this.changes,
    required this.published,
    required this.unreadable,
  });

  /// Devices whose data was read (this one included).
  final int devices;
  final AppliedChanges changes;

  /// Whether this device stored a new snapshot.
  final bool published;

  /// Stored snapshots of this code that couldn't be opened (damaged).
  final int unreadable;
}

/// Exchanges app data with the user's other devices through a folder in
/// the sync account.
///
/// Each device keeps exactly one message in the folder: its sealed
/// snapshot (see `mail_appsync`). An exchange reads the others', merges
/// everything, applies the result here, and replaces this device's
/// message if what it knows changed. Devices never write each other's
/// messages, so two of them syncing at once can't overwrite one another.
///
/// When neither this device's data nor the folder (its STATUS counters)
/// changed since the last exchange, there is nothing to exchange, and
/// nothing is downloaded. A new account or folder here counts as a
/// change: there may be data for it that could not be used before.
final class AppDataSync {
  AppDataSync(this._store, this._codes, {DateTime Function()? now})
    : _snapshotter = AppDataSnapshotter(_store),
      _now = now ?? DateTime.now;

  final MailStore _store;
  final SyncCodeProvider _codes;
  final AppDataSnapshotter _snapshotter;
  final DateTime Function() _now;

  static const syncHeader = 'X-Citusmail-Sync';
  static const deviceHeader = 'X-Citusmail-Device';
  static const attachmentName = 'citusmail-sync.bin';

  /// Most snapshot messages read in one exchange.
  static const maxMessages = 50;

  /// The account chosen to carry the data (its id).
  static const accountSetting = IntSetting('sync.account');

  /// The address of the account to carry the data, when it wasn't here
  /// yet as this device joined.
  static const awaitedSetting = StringSetting('sync.awaitedAccount');

  /// What this device last stored in the folder, summed up.
  static const publishedSetting = StringSetting('sync.published');

  /// How the last exchange went.
  static const statusSetting = JsonSetting<AppDataSyncStatus?>(
    'sync.status',
    fallback: null,
    fromJson: _statusFromJson,
    toJson: _statusToJson,
  );

  /// What the last exchange left: the folder's counters, this device's
  /// data and its accounts' folders, summed up.
  static const exchangedSetting = StringSetting('sync.exchanged');

  static AppDataSyncStatus _statusFromJson(Object? json) {
    final map = json! as Map<String, Object?>;
    return AppDataSyncStatus(
      at: DateTime.fromMillisecondsSinceEpoch(map['at']! as int, isUtc: true),
      devices: map['devices'] as int? ?? 0,
      unreadable: map['unreadable'] as int? ?? 0,
      problem: map['problem'] as String?,
    );
  }

  static Object? _statusToJson(AppDataSyncStatus? status) => {
    'at': status!.at.millisecondsSinceEpoch,
    'devices': status.devices,
    'unreadable': status.unreadable,
    'problem': ?status.problem,
  };

  /// The account whose mailbox carries the data: the one chosen, else the
  /// first account. Null while it isn't here or waits for sign-in, as it
  /// can't reach the sync folder yet; another account's mailbox would split the
  /// data.
  Account? get account => accountIn(_store);

  /// [account], for code without an [AppDataSync].
  static Account? accountIn(MailStore store) => switch (chosenIn(store)) {
    final a? when !a.needsSignIn => a,
    _ => null,
  };

  /// The chosen account even while it waits for sign-in (the settings
  /// screen shows it): the one chosen, else the first signed-in account.
  /// Null while the one it was set up with isn't here ([awaitedIn]).
  static Account? chosenIn(MailStore store) {
    final all = store.accounts.all();
    if (awaitedSetting.readOrNull(store.settings)?.toLowerCase()
        case final address?) {
      return all.where((a) => a.email.toLowerCase() == address).firstOrNull;
    }
    final chosen = switch (accountSetting.readOrNull(store.settings)) {
      final id? => AccountId(id),
      null => null,
    };
    return all.where((a) => a.id == chosen).firstOrNull ??
        all.where((a) => !a.needsSignIn).firstOrNull;
  }

  static void chooseAccount(MailStore store, Account account) =>
      store.transaction(() {
        accountSetting.write(store.settings, account.id.value);
        awaitedSetting.clear(store.settings);
      });

  /// The account of [address] carries the data on the user's other
  /// devices: exchanges wait until it is signed in to here.
  static void awaitAccount(MailStore store, String address) =>
      store.transaction(() {
        awaitedSetting.write(store.settings, address);
        accountSetting.clear(store.settings);
      });

  /// The address given to [awaitAccount] while no account here has it.
  static String? awaitedIn(MailStore store) => chosenIn(store) == null
      ? awaitedSetting.readOrNull(store.settings)
      : null;

  /// How the last exchange went, or null if none happened yet.
  static AppDataSyncStatus? statusIn(MailStore store) =>
      statusSetting.read(store.settings);

  /// Records a failed exchange (the sync of mail itself went on).
  void recordProblem(String problem) => statusSetting.write(
    _store.settings,
    AppDataSyncStatus(
      at: _now().toUtc(),
      devices: statusIn(_store)?.devices ?? 0,
      unreadable: 0,
      problem: problem,
    ),
  );

  /// Exchanges data over [imap], a logged-in connection of [syncAccount].
  /// Returns null when sync is off or this isn't the sync account.
  Future<AppDataSyncReport?> run(ImapClient imap, Account syncAccount) async {
    if (syncAccount.id != account?.id) return null;
    // Here and signed in: from now on chosen like any other, so removing
    // it later doesn't wait for it again.
    if (awaitedSetting.readOrNull(_store.settings) != null) {
      chooseAccount(_store, syncAccount);
    }
    final text = await _codes.syncCode();
    final code = text == null ? null : SyncCode.parse(text);
    if (code == null) return null;
    final keys = code.keys;
    final sealer = SnapshotSealer(keys);
    final me = _snapshotter.device;

    // Nothing changed here or on the server since the last exchange?
    if (_existingFolder(syncAccount) case final existing?) {
      final state = await _state(
        imap,
        existing,
        syncAccount,
        keys.syncId,
        records: _recordsHere(),
        places: _places(),
      );
      if (exchangedSetting.readOrNull(_store.settings) == state) {
        final last = statusIn(_store);
        final devices = last?.devices ?? 1;
        final unreadable = last?.unreadable ?? 0;
        _writeStatus(devices: devices, unreadable: unreadable);
        return AppDataSyncReport(
          devices: devices,
          changes: AppliedChanges(),
          published: false,
          unreadable: unreadable,
        );
      }
    }

    final folder = await _folder(imap, syncAccount);
    await imap.select(folder);

    final (:found, :remote, :ours, :unreadable) = await _read(
      imap,
      sealer,
      keys.syncId,
      me,
    );

    final now = _now().toUtc().millisecondsSinceEpoch;
    final local = _snapshotter.localRecords();
    final merged = SyncSnapshot.merge([
      SyncSnapshot(device: me, createdAt: now, records: local.values.toList()),
      ...remote.values,
    ]);
    final changes = _snapshotter.apply(merged);
    // Now, not after the exchange: what changes here meanwhile (a setting,
    // a folder found) is not in it.
    final places = _places();
    final here = _recordsHere();

    final published = await _publish(
      imap,
      syncAccount,
      folder,
      sealer,
      syncId: keys.syncId,
      device: me,
      createdAt: now,
      merged: merged,
      ours: ours,
    );
    // The folder now, before the last look at it: what comes later changes
    // its counters. Opened again for that look to see all they count.
    final state = await _state(
      imap,
      folder,
      syncAccount,
      keys.syncId,
      records: here,
      places: places,
    );
    final (:current, :mine) = await _cleanUp(imap, folder, keys.syncId, me);

    _writeStatus(devices: remote.length + 1, unreadable: unreadable);
    // Another device's snapshot came during the exchange: the next one
    // reads it. (Told by the searches, as APPEND may not give our UID.)
    if (current.difference({...found, ...mine}).isEmpty) {
      exchangedSetting.write(_store.settings, state);
    } else {
      exchangedSetting.clear(_store.settings);
    }
    return AppDataSyncReport(
      devices: remote.length + 1,
      changes: changes,
      published: published,
      unreadable: unreadable,
    );
  }

  /// Everyone's snapshots for this code (ours included): the messages
  /// [found], the other devices' newest, and the uids of [ours].
  Future<
    ({
      List<int> found,
      Map<String, SyncSnapshot> remote,
      List<int> ours,
      int unreadable,
    })
  >
  _read(
    ImapClient imap,
    SnapshotSealer sealer,
    String syncId,
    String me,
  ) async {
    final found = await _find(imap, syncHeader, syncId)
      ..sort();
    final uids = found.length > maxMessages
        ? found.sublist(found.length - maxMessages)
        : found;
    final remote = <String, SyncSnapshot>{};
    final ours = <int>[];
    var unreadable = 0;
    if (uids.isNotEmpty) {
      final fetched = await imap.uidFetch(
        SequenceSet.of(uids),
        FetchItems(fullMessage: true),
      );
      for (final message in fetched.messages) {
        final raw = message.sections[''];
        final uid = message.uid;
        if (raw == null || uid == null) continue;
        final parsed = _parse(raw, syncId);
        if (parsed == null) {
          unreadable++;
          continue;
        }
        final (device, bytes) = parsed;
        if (device == me) {
          ours.add(uid);
          continue; // this device's own state is what's in the store
        }
        try {
          final snapshot = sealer.open(bytes, device: device);
          final previous = remote[device];
          if (previous == null || snapshot.createdAt > previous.createdAt) {
            remote[device] = snapshot;
          }
        } on AuthenticationFailed {
          unreadable++;
        } on FormatException {
          unreadable++;
        }
      }
    }
    return (found: found, remote: remote, ours: ours, unreadable: unreadable);
  }

  /// Stores this device's snapshot of [merged] in place of [ours], when
  /// what it knows differs from what it last stored, or its message is
  /// gone. Returns whether it did.
  Future<bool> _publish(
    ImapClient imap,
    Account syncAccount,
    String folder,
    SnapshotSealer sealer, {
    required String syncId,
    required String device,
    required int createdAt,
    required Map<String, SyncRecord> merged,
    required List<int> ours,
  }) async {
    final records = merged.values.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    final fingerprint = '$syncId:${_fingerprint(records)}';
    if (ours.isNotEmpty &&
        publishedSetting.readOrNull(_store.settings) == fingerprint) {
      return false;
    }
    final snapshot = SyncSnapshot(
      device: device,
      createdAt: createdAt,
      records: records,
    );
    await imap.append(
      folder,
      _message(syncAccount, syncId, device, sealer.seal(snapshot)),
      flags: const {r'\Seen'},
    );
    await _remove(imap, ours);
    publishedSetting.write(_store.settings, fingerprint);
    return true;
  }

  /// Removes this device's messages from an earlier code, of no use now.
  /// Returns the current snapshots and all of this device's messages.
  Future<({Set<int> current, List<int> mine})> _cleanUp(
    ImapClient imap,
    String folder,
    String syncId,
    String me,
  ) async {
    await imap.select(folder);
    // Searched again: the snapshot just stored is current, not stale.
    final current = (await _find(imap, syncHeader, syncId)).toSet();
    final mine = await _find(imap, deviceHeader, me);
    await _remove(imap, [
      for (final uid in mine)
        if (!current.contains(uid)) uid,
    ]);
    return (current: current, mine: mine);
  }

  /// Removes this device's stored data from the folder (sync turned off
  /// here). Other devices keep theirs.
  Future<void> forget(ImapClient imap, Account syncAccount) async {
    final folder = _store.mailboxes
        .forAccount(syncAccount.id)
        .where((m) => m.isAppData)
        .firstOrNull;
    if (folder != null) {
      await imap.select(folder.encodedName);
      final mine = await imap.uidSearch(
        SearchCriteria.header(deviceHeader, _snapshotter.device),
      );
      await _remove(imap, mine.matches.toList());
    }
    publishedSetting.clear(_store.settings);
    statusSetting.clear(_store.settings);
    exchangedSetting.clear(_store.settings);
    _store.appDataSync.reset();
  }

  void _writeStatus({required int devices, required int unreadable}) =>
      statusSetting.write(
        _store.settings,
        AppDataSyncStatus(
          at: _now().toUtc(),
          devices: devices,
          unreadable: unreadable,
        ),
      );

  /// The folder's counters (STATUS), this device's [records]
  /// ([_recordsHere]) and [places]: when all are as the last exchange left
  /// them, nothing changed.
  Future<String> _state(
    ImapClient imap,
    String folder,
    Account account,
    String syncId, {
    required String records,
    required String places,
  }) async {
    final status = await imap.status(folder);
    return '${account.id.value}:$syncId:${status.uidValidity}:${status.uidNext}:'
        '${status.messages}:$records:$places';
  }

  /// A digest of this device's data.
  String _recordsHere() => _fingerprint(
    _snapshotter.localRecords().values.toList()
      ..sort((a, b) => a.key.compareTo(b.key)),
  );

  /// A digest of the accounts and folders here, which other devices' data
  /// is for: what can't be used without one is applied once it is there.
  String _places() => _digest([
    for (final account in _store.accounts.all())
      [
        account.email.toLowerCase(),
        ..._store.mailboxes
            .forAccount(account.id)
            .map((m) => m.encodedName)
            .toList()
          ..sort(),
      ],
  ]);

  String? _existingFolder(Account account) => _store.mailboxes
      .forAccount(account.id)
      .where((m) => m.isAppData)
      .firstOrNull
      ?.encodedName;

  /// The data folder's server name, created if missing.
  Future<String> _folder(ImapClient imap, Account account) async {
    final existing = _existingFolder(account);
    if (existing != null) return existing;
    final encoded = FolderNames.newFolder(
      _store.mailboxes.forAccount(account.id),
      StoredMailbox.appDataName,
    );
    await imap.create(encoded); // an existing folder counts as created
    _store.mailboxes.replaceAll(account.id, await imap.listMailboxes());
    return encoded;
  }

  /// The messages with [header] [value], but those [_remove] could only
  /// mark as deleted.
  Future<List<int>> _find(ImapClient imap, String header, String value) async =>
      (await imap.uidSearch(
        SearchCriteria.and([
          SearchCriteria.header(header, value),
          SearchCriteria.undeleted(),
        ]),
      )).matches.toList();

  Future<void> _remove(ImapClient imap, List<int> uids) async {
    if (uids.isEmpty) return;
    final set = SequenceSet.of(uids);
    await imap.uidStore(set, FlagChange.add, {r'\Deleted'});
    // Only these messages: other devices' stay. Without UIDPLUS they stay
    // marked as deleted, and are not read again ([_find]).
    if (imap.capabilities.has('UIDPLUS')) await imap.uidExpunge(set);
  }

  /// The device id and sealed bytes in a stored message, or null if it
  /// isn't one of this code's snapshots.
  static (String, Uint8List)? _parse(Uint8List raw, String syncId) {
    final message = const MimeParser().parse(raw);
    if (message.headers.value(syncHeader)?.trim() != syncId) return null;
    final device = message.headers.value(deviceHeader)?.trim();
    if (device == null || !RegExp(r'^[0-9a-f]{8,64}$').hasMatch(device)) {
      return null;
    }
    for (final part in message.attachments) {
      if (part.filename == attachmentName) {
        return (device, part.decodeBody().bytes);
      }
    }
    return null;
  }

  /// A message holding [sealed]: a short note for anyone who opens the
  /// folder in another mail app, and the data as an attachment.
  Uint8List _message(
    Account account,
    String syncId,
    String device,
    Uint8List sealed,
  ) {
    final at = account.email.lastIndexOf('@');
    final self = MailAddress(
      localPart: account.email.substring(0, at),
      domain: account.email.substring(at + 1),
    );
    final built = MessageBuilder().build(
      OutgoingMessage(
        from: self,
        to: [self],
        subject: 'Citusmail sync data - please keep',
        textBody:
            'Citusmail keeps your settings the same on all your devices with '
            'this message. Its content is encrypted; only your devices can '
            'read it. Deleting it only makes your devices exchange the data '
            'again.\n',
        attachments: [
          OutgoingAttachment(
            filename: attachmentName,
            mimeType: 'application/octet-stream',
            bytes: sealed,
          ),
        ],
      ),
    );
    return Uint8List.fromList([
      ...ascii.encode('$syncHeader: $syncId\r\n$deviceHeader: $device\r\n'),
      ...built.bytes,
    ]);
  }

  static String _fingerprint(List<SyncRecord> records) =>
      _digest([for (final r in records) r.toJson()]);

  static String _digest(Object? json) =>
      sha256.convert(utf8.encode(jsonEncode(json))).toString();
}
