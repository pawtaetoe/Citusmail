// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:io';

import 'package:mail_appsync/mail_appsync.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_sync/mail_sync.dart';
import 'package:test/test.dart';

/// A device: its own store with the same account and folders.
final class _Device {
  _Device(String name) {
    directory = Directory.systemTemp.createTempSync('app_data_$name');
    store = MailStore.open('${directory.path}/mail.db', DatabaseKey.generate());
    account = store.accounts.add(
      NewAccount(
        email: 'Carol@citusmail.test',
        username: 'carol',
        imap: ServerSettings(
          host: 'h.example',
          port: 993,
          security: ConnectionSecurity.implicitTls,
        ),
        smtp: ServerSettings(
          host: 'h.example',
          port: 465,
          security: ConnectionSecurity.implicitTls,
        ),
      ),
    );
    store.mailboxes.replaceAll(account.id, [
      ImapMailboxInfo(
        encodedName: 'INBOX',
        delimiter: '.',
        attributes: const {},
      ),
      ImapMailboxInfo(
        encodedName: 'INBOX.Receipts',
        delimiter: '.',
        attributes: const {},
      ),
    ]);
    snapshotter = AppDataSnapshotter(store);
  }

  late final Directory directory;
  late final MailStore store;
  late final Account account;
  late final AppDataSnapshotter snapshotter;

  StoredMailbox get receipts => store.mailboxes
      .forAccount(account.id)
      .firstWhere((m) => m.encodedName == 'INBOX.Receipts');

  void close() {
    store.close();
    directory.deleteSync(recursive: true);
  }
}

/// What a real exchange does, without the server: merge both devices'
/// records and apply the result to each.
void _exchange(_Device a, _Device b) {
  final merged = SyncSnapshot.merge([
    SyncSnapshot(
      device: a.snapshotter.device,
      createdAt: 0,
      records: a.snapshotter.localRecords().values.toList(),
    ),
    SyncSnapshot(
      device: b.snapshotter.device,
      createdAt: 0,
      records: b.snapshotter.localRecords().values.toList(),
    ),
  ]);
  a.snapshotter.apply(merged);
  b.snapshotter.apply(merged);
}

void main() {
  late _Device phone;
  late _Device laptop;
  setUp(() {
    phone = _Device('phone');
    laptop = _Device('laptop');
  });
  tearDown(() {
    phone.close();
    laptop.close();
  });

  test('every kind of data reaches the other device, times kept', () {
    final at = DateTime.utc(2026, 10, 20, 9);
    phone.store.blocks.block(BlockKind.domain, 'spam.example', now: at);
    phone.store.imageSenders.allow('news@shop.example', now: at);
    phone.store.unsubscriptions.record(
      accountId: phone.account.id,
      listKey: 'list:weekly.shop.example',
      listName: 'Shop Weekly',
      kind: UnsubscribeKind.oneClick,
      now: at,
    );
    phone.store.folderRules.add(
      accountId: phone.account.id,
      mailboxId: phone.receipts.id,
      field: RuleField.fromDomain,
      value: 'shop.example',
      now: at,
    );

    _exchange(phone, laptop);

    final block = laptop.store.blocks.all().single;
    expect(
      (block.kind, block.value, block.since),
      (BlockKind.domain, 'spam.example', at),
    );
    expect(laptop.store.imageSenders.isAllowed('news@shop.example'), isTrue);
    final unsub = laptop.store.unsubscriptions.find(
      laptop.account.id,
      'list:weekly.shop.example',
    )!;
    expect(
      (unsub.listName, unsub.kind, unsub.at),
      ('Shop Weekly', UnsubscribeKind.oneClick, at),
    );
    final rule = laptop.store.folderRules.forMailbox(laptop.receipts.id).single;
    expect(
      (rule.field, rule.value, rule.appliesFrom),
      (RuleField.fromDomain, 'shop.example', at),
    );

    // A second exchange changes nothing.
    final before = laptop.snapshotter.localRecords().length;
    _exchange(phone, laptop);
    expect(laptop.snapshotter.localRecords().length, before);
    expect(laptop.store.blocks.all(), hasLength(1));
  });

  test('removals reach the other device and are not undone', () {
    phone.store.blocks.block(
      BlockKind.address,
      'a@x.example',
      now: DateTime.utc(2026, 10, 1),
    );
    _exchange(phone, laptop);
    expect(laptop.store.blocks.all(), hasLength(1));

    final block = laptop.store.blocks.all().single;
    laptop.store.blocks.unblock(block.id, at: DateTime.utc(2026, 10, 2));
    _exchange(phone, laptop);
    expect(phone.store.blocks.all(), isEmpty, reason: 'removed on the laptop');
    expect(laptop.store.blocks.all(), isEmpty);

    // Blocking again later wins over the old removal.
    phone.store.blocks.block(
      BlockKind.address,
      'a@x.example',
      now: DateTime.utc(2026, 10, 3),
    );
    _exchange(phone, laptop);
    expect(laptop.store.blocks.all(), hasLength(1));
  });

  test(
    'data for an account or folder this device lacks is kept and passed on',
    () {
      phone.store.mailboxes.replaceAll(phone.account.id, [
        ImapMailboxInfo(
          encodedName: 'INBOX',
          delimiter: '.',
          attributes: const {},
        ),
        ImapMailboxInfo(
          encodedName: 'INBOX.Receipts',
          delimiter: '.',
          attributes: const {},
        ),
        ImapMailboxInfo(
          encodedName: 'INBOX.Travel',
          delimiter: '.',
          attributes: const {},
        ),
      ]);
      final travel = phone.store.mailboxes
          .forAccount(phone.account.id)
          .firstWhere((m) => m.encodedName == 'INBOX.Travel');
      phone.store.folderRules.add(
        accountId: phone.account.id,
        mailboxId: travel.id,
        field: RuleField.fromAddress,
        value: 'trips@air.example',
      );
      _exchange(phone, laptop);
      expect(laptop.store.folderRules.forAccount(laptop.account.id), isEmpty);

      // The laptop still carries it: a third device gets it from the laptop.
      final tablet = _Device('tablet');
      addTearDown(tablet.close);
      tablet.store.mailboxes.replaceAll(tablet.account.id, [
        ImapMailboxInfo(
          encodedName: 'INBOX',
          delimiter: '.',
          attributes: const {},
        ),
        ImapMailboxInfo(
          encodedName: 'INBOX.Travel',
          delimiter: '.',
          attributes: const {},
        ),
      ]);
      _exchange(laptop, tablet);
      expect(
        tablet.store.folderRules.forAccount(tablet.account.id).single.value,
        'trips@air.example',
      );
    },
  );

  test('Screener decisions follow the user, changes and Undo too', () {
    phone.store.screener.decide(
      ScreenerKind.address,
      'ana@studio.example',
      ScreenerDecision.letIn,
      now: DateTime.utc(2026, 10, 1),
    );
    phone.store.screener.decide(
      ScreenerKind.domain,
      'deals.example',
      ScreenerDecision.screenOut,
      now: DateTime.utc(2026, 10, 1),
    );
    _exchange(phone, laptop);
    expect(
      laptop.store.screener.all().map((s) => (s.kind, s.value, s.decision)),
      unorderedEquals([
        (ScreenerKind.address, 'ana@studio.example', ScreenerDecision.letIn),
        (ScreenerKind.domain, 'deals.example', ScreenerDecision.screenOut),
      ]),
    );

    // Changed on the laptop later: the phone follows.
    laptop.store.screener.decide(
      ScreenerKind.address,
      'ana@studio.example',
      ScreenerDecision.screenOut,
      now: DateTime.utc(2026, 10, 5),
    );
    _exchange(phone, laptop);
    expect(
      phone.store.screener.matching('ana@studio.example')!.decision,
      ScreenerDecision.screenOut,
    );

    // Removed on the phone (Undo, or changed in Settings): gone on both.
    final deals = phone.store.screener.find(
      ScreenerKind.domain,
      'deals.example',
    )!;
    phone.store.screener.remove(deals.id, at: DateTime.utc(2026, 10, 6));
    _exchange(phone, laptop);
    expect(
      laptop.store.screener.find(ScreenerKind.domain, 'deals.example'),
      isNull,
    );
    expect(phone.store.screener.all(), hasLength(1));
  });

  test('deleting a rule on one device removes it on the other', () {
    final rule = phone.store.folderRules.add(
      accountId: phone.account.id,
      mailboxId: phone.receipts.id,
      field: RuleField.subject,
      value: 'receipt',
      now: DateTime.utc(2026, 10, 1),
    );
    _exchange(phone, laptop);
    expect(
      laptop.store.folderRules.forMailbox(laptop.receipts.id),
      hasLength(1),
    );
    phone.store.folderRules.remove(rule.id, at: DateTime.utc(2026, 10, 5));
    _exchange(phone, laptop);
    expect(laptop.store.folderRules.forMailbox(laptop.receipts.id), isEmpty);
  });

  test('sign-offs and account defaults follow the user, removals too', () {
    final at = DateTime.utc(2026, 11, 10, 9);
    final work = phone.store.signOffs.add(
      name: 'Work',
      text: 'Best regards,\nCarol Diaz\nFluminaris',
      separator: true,
      now: at,
    );
    final short = phone.store.signOffs.add(name: 'Short', text: '– C', now: at);
    phone.store.signOffs.setDefaults(
      'carol@citusmail.test',
      SignOffDefaults(
        newMail: work.id,
        repliesSameAsNew: false,
        replies: short.id,
        changedAt: at,
      ),
    );
    // An account only the phone has: kept for later, not applied.
    phone.store.signOffs.setDefaults(
      'gone@citusmail.test',
      SignOffDefaults(newMail: work.id, changedAt: at),
    );

    _exchange(phone, laptop);

    expect(laptop.store.signOffs.all(), [work, short]);
    expect(laptop.store.signOffs.all().first.separator, isTrue);
    expect(laptop.store.signOffs.all().first.changedAt, at);
    expect(
      laptop.store.signOffs.defaultFor('Carol@citusmail.test', reply: true),
      short,
    );
    expect(laptop.store.signOffs.allDefaults().keys, ['carol@citusmail.test']);

    // Edited on the laptop, removed on the phone: both reach the other.
    laptop.store.signOffs.update(
      work.copyWith(text: 'Kind regards,\nCarol'),
      now: at.add(const Duration(hours: 1)),
    );
    phone.store.signOffs.remove(short.id, at: at.add(const Duration(hours: 2)));
    _exchange(phone, laptop);
    for (final device in [phone, laptop]) {
      expect(device.store.signOffs.all().map((s) => s.text), [
        'Kind regards,\nCarol',
      ]);
      expect(
        device.store.signOffs.defaultFor('carol@citusmail.test', reply: true),
        isNull,
      );
    }

    // A second exchange changes nothing.
    final before = laptop.snapshotter.localRecords().length;
    _exchange(phone, laptop);
    expect(laptop.snapshotter.localRecords().length, before);
  });

  test('a too long key stays on its device, the rest still syncs', () {
    // `snooze:["id"]` is 11 longer than the id; 600 is the most sent.
    final fits = 'f' * 589;
    final tooLong = 't' * 590;
    // Each quote takes two characters in a key.
    final address = '${'"' * 300}@evil.example';
    final until = DateTime.now().add(const Duration(days: 1));
    phone.store.snoozes.snooze(fits, until);
    phone.store.snoozes.snooze(tooLong, until);
    phone.store.blocks.block(BlockKind.address, address);
    phone.store.blocks.block(BlockKind.domain, 'spam.example');

    _exchange(phone, laptop);
    expect(laptop.store.snoozes.find(fits), isNotNull);
    expect(laptop.store.snoozes.find(tooLong), isNull);
    expect(laptop.store.blocks.all().map((b) => b.value), ['spam.example']);

    // Its removal has the same key, so that stays here too.
    phone.store.snoozes.cancel(tooLong);
    _exchange(phone, laptop);
    expect(phone.store.snoozes.find(tooLong), isNull);
    expect(laptop.store.snoozes.find(fits), isNotNull);
  });

  test('removed image senders and unsubscribes are removed there too', () {
    phone.store.imageSenders.allow('news@shop.example');
    phone.store.unsubscriptions.record(
      accountId: phone.account.id,
      listKey: 'list:weekly.shop.example',
      listName: 'Shop Weekly',
      kind: UnsubscribeKind.oneClick,
      now: DateTime.utc(2026, 10, 1),
    );
    _exchange(phone, laptop);
    phone.store.imageSenders.remove(phone.store.imageSenders.all().single.id);
    phone.store.unsubscriptions.remove(
      phone.store.unsubscriptions.forAccount(phone.account.id).single.id,
    );
    _exchange(phone, laptop);
    expect(laptop.store.imageSenders.all(), isEmpty);
    expect(laptop.store.unsubscriptions.forAccount(laptop.account.id), isEmpty);
  });

  test('records are listed kind by kind, then account by account', () {
    final store = phone.store;
    store.folderRules.add(
      accountId: phone.account.id,
      mailboxId: phone.receipts.id,
      field: RuleField.subject,
      value: 'receipt',
    );
    store.unsubscriptions.record(
      accountId: phone.account.id,
      listKey: 'list:weekly.shop.example',
      listName: 'Shop Weekly',
      kind: UnsubscribeKind.oneClick,
      now: DateTime.utc(2026, 10, 1),
    );
    SyncedPreferences.keptSenders.write(store.settings, ['a@x.example']);
    store.signOffs.add(
      name: 'Short',
      text: 'C',
      now: DateTime.utc(2026, 10, 1),
    );
    store.signOffs.setDefaults(
      phone.account.email,
      SignOffDefaults(changedAt: DateTime.utc(2026, 10, 1)),
    );
    store.snoozes.snooze('q3@x', DateTime.utc(2027));
    store.screener.decide(
      ScreenerKind.domain,
      'deals.example',
      ScreenerDecision.screenOut,
    );
    store.imageSenders.allow('news@shop.example');
    store.blocks.block(BlockKind.domain, 'gone.example');
    store.blocks.unblock(store.blocks.all().single.id);
    store.blocks.block(BlockKind.domain, 'spam.example');

    expect(phone.snapshotter.localRecords().values.map((r) => r.kind), [
      RecordKind.block,
      RecordKind.imageSender,
      RecordKind.screener,
      RecordKind.snooze,
      RecordKind.signOff,
      RecordKind.signOffDefaults,
      RecordKind.account,
      RecordKind.unsubscribe,
      RecordKind.folderRule,
      RecordKind.preference,
      RecordKind.block, // the removal
    ]);
  });

  test('each device has its own id', () {
    expect(phone.snapshotter.device, hasLength(32));
    expect(
      phone.snapshotter.device,
      phone.snapshotter.device,
      reason: 'stable',
    );
    expect(phone.snapshotter.device, isNot(laptop.snapshotter.device));
  });

  test('the sync folder is recognised under any layout', () {
    StoredMailbox box(String name, String? delimiter) => StoredMailbox(
      id: MailboxId(1),
      accountId: AccountId(1),
      encodedName: name,
      name: name,
      selectable: true,
      syncState: const MailboxSyncState(),
      delimiter: delimiter,
    );
    expect(box('Citusmail Sync', '/').isAppData, isTrue);
    expect(box('INBOX.Citusmail Sync', '.').isAppData, isTrue);
    expect(box('INBOX.Citusmail', '.').isAppData, isFalse);
    expect(box('Projects', '/').isAppData, isFalse);
  });

  group('accounts', () {
    final longAgo = DateTime.utc(2026, 1, 2, 8);
    const email = 'alice@example.com';

    Account addAlice() => phone.store.accounts.add(
      NewAccount(
        email: 'Alice@example.com',
        displayName: 'Alice',
        username: 'alice',
        imap: ServerSettings(
          host: 'imap.example.com',
          port: 993,
          security: ConnectionSecurity.implicitTls,
        ),
        smtp: ServerSettings(
          host: 'smtp.example.com',
          port: 587,
          security: ConnectionSecurity.startTls,
        ),
        oauthProvider: 'google',
      ),
    );

    Account? aliceOn(_Device d) => d.store.accounts
        .all()
        .where((a) => a.email.toLowerCase() == email)
        .firstOrNull;

    test('are published with their settings only', () {
      addAlice();
      final record = phone.snapshotter.localRecords().values.singleWhere(
        (r) => r.kind == RecordKind.account && r.key.contains(email),
      );
      expect(record.data.keys.toSet(), {
        'email',
        'displayName',
        'username',
        'imap',
        'smtp',
        'oauthProvider',
        'order',
      });
      final synced = SyncedAccount.fromJson(record.data);
      expect(synced.imap.host, 'imap.example.com');
      expect(synced.smtp.security, ConnectionSecurity.startTls.name);
      expect(synced.oauthProvider, 'google');
    });

    test('arrive waiting for sign-in, with their settings', () {
      final mine = addAlice();
      final changes = _applied(phone, laptop);
      expect(changes.accounts, isTrue);
      final there = aliceOn(laptop)!;
      expect(there.needsSignIn, isTrue);
      expect(there.displayName, 'Alice');
      expect(there.imap.host, 'imap.example.com');
      expect(there.smtp.port, 587);
      expect(there.oauthProvider, 'google');
      expect(there.createdAt, mine.createdAt);
      expect(mine.needsSignIn, isFalse);
      // The existing account on both is left as it was.
      expect(laptop.store.accounts.byId(laptop.account.id)!.needsSignIn, false);

      // A second exchange adds nothing more.
      _exchange(phone, laptop);
      expect(laptop.store.accounts.all(), hasLength(2));
    });

    test('a removal takes away an account still waiting for sign-in', () {
      final mine = addAlice();
      _exchange(phone, laptop);
      phone.store.accounts.removeAndRecord(
        mine,
        at: mine.createdAt.add(const Duration(minutes: 1)),
      );
      final changes = _applied(phone, laptop);
      expect(changes.accounts, isTrue);
      expect(aliceOn(laptop), isNull);
      expect(aliceOn(phone), isNull);
    });

    test('a removal never takes an account signed in here', () {
      final mine = addAlice();
      _exchange(phone, laptop);
      laptop.store.accounts.markSignedIn(aliceOn(laptop)!.id);
      phone.store.accounts.removeAndRecord(
        mine,
        at: mine.createdAt.add(const Duration(minutes: 1)),
      );
      _exchange(phone, laptop);
      final kept = aliceOn(laptop)!;
      expect(kept.needsSignIn, isFalse);
      expect(aliceOn(phone), isNull, reason: 'not brought back either');
    });

    test('changes on a device that keeps it never undo a removal', () {
      final mine = addAlice();
      _exchange(phone, laptop);
      final there = aliceOn(laptop)!;
      laptop.store.accounts.markSignedIn(there.id);
      phone.store.accounts.removeAndRecord(
        mine,
        at: mine.createdAt.add(const Duration(minutes: 1)),
      );
      // Edited and moved on the laptop after the removal.
      laptop.store.accounts.update(
        Account(
          id: there.id,
          email: there.email,
          displayName: 'Alice at work',
          username: there.username,
          imap: there.imap,
          smtp: there.smtp,
          sortOrder: there.sortOrder,
          createdAt: there.createdAt,
          oauthProvider: there.oauthProvider,
        ),
      );
      laptop.store.accounts.reorder([there.id, laptop.account.id]);
      for (var round = 0; round < 3; round++) {
        _exchange(phone, laptop);
      }
      expect(aliceOn(phone), isNull);
      final record = phone.snapshotter.localRecords().values.singleWhere(
        (r) => r.kind == RecordKind.account && r.key.contains(email),
      );
      expect(record.deleted, isTrue);
      final kept = aliceOn(laptop)!;
      expect(kept.needsSignIn, isFalse);
      expect(kept.displayName, 'Alice at work');
    });

    test('one added here again after a removal comes back', () {
      final first = addAlice();
      phone.store.accounts.removeAndRecord(first, at: longAgo);
      addAlice();
      _exchange(phone, laptop);
      expect(aliceOn(laptop)?.needsSignIn, isTrue);
    });

    // What another device may send about an account.
    SyncRecord fromPeer(
      DateTime at, {
      String keyEmail = email,
      bool deleted = false,
    }) => SyncRecord(
      key: AppDataKeys.account(keyEmail),
      kind: RecordKind.account,
      changedAt: at.millisecondsSinceEpoch,
      device: 'zzzz-peer',
      deleted: deleted,
      data: deleted
          ? const {}
          : SyncedAccount(
              email: email,
              displayName: 'Changed',
              username: 'changed',
              imap: const SyncedServer(
                host: 'mail.other.example',
                port: 993,
                security: 'implicitTls',
              ),
              smtp: const SyncedServer(
                host: 'mail.other.example',
                port: 465,
                security: 'implicitTls',
              ),
              order: 0,
              oauthProvider: 'microsoft',
            ).toJson(),
    );

    AppliedChanges receive(SyncRecord record) => phone.snapshotter.apply(
      SyncSnapshot.merge([
        SyncSnapshot(
          device: phone.snapshotter.device,
          createdAt: 0,
          records: phone.snapshotter.localRecords().values.toList(),
        ),
        SyncSnapshot(device: 'zzzz-peer', createdAt: 0, records: [record]),
      ]),
    );

    List<Object?> fields(Account a) => [
      a.id,
      a.email,
      a.displayName,
      a.username,
      a.imap,
      a.smtp,
      a.sortOrder,
      a.createdAt,
      a.oauthProvider,
      a.needsSignIn,
      a.keychainKey,
    ];

    final later = DateTime.now().toUtc().add(const Duration(days: 1));

    test('a newer record changes nothing of one signed in here', () {
      final mine = addAlice();
      receive(fromPeer(later));
      expect(fields(aliceOn(phone)!), fields(mine));
    });

    test('nor does a removal followed by a newer record', () {
      final mine = addAlice();
      receive(fromPeer(later, deleted: true));
      receive(fromPeer(later.add(const Duration(days: 1))));
      expect(fields(aliceOn(phone)!), fields(mine));
    });

    test('a record under another key naming it is refused', () {
      final mine = addAlice();
      final changes = receive(fromPeer(later, keyEmail: 'bob@example.com'));
      expect(changes.skipped, 1);
      expect(fields(aliceOn(phone)!), fields(mine));
      expect(phone.store.accounts.all(), hasLength(2));
    });

    test('a waiting one replaced gets a new keychain entry', () {
      receive(fromPeer(DateTime.utc(2026)));
      final first = aliceOn(phone)!;
      receive(fromPeer(later, deleted: true));
      receive(fromPeer(later.add(const Duration(days: 1))));
      final again = aliceOn(phone)!;
      expect(again.needsSignIn, isTrue);
      expect(again.keychainKey, isNot(first.keychainKey));
    });

    test('a chosen sync account waiting for sign-in pauses the exchange', () {
      addAlice();
      _exchange(phone, laptop);
      final pending = aliceOn(laptop)!;
      AppDataSync.chooseAccount(laptop.store, pending);
      // Not the laptop's other account: that would split the data.
      expect(AppDataSync.accountIn(laptop.store), isNull);
      expect(AppDataSync.chosenIn(laptop.store)?.id, pending.id);
      laptop.store.accounts.markSignedIn(pending.id);
      expect(AppDataSync.accountIn(laptop.store)?.id, pending.id);
    });

    test('an awaited sync account carries the data once it is here', () {
      AppDataSync.awaitAccount(laptop.store, 'Alice@example.com');
      expect(AppDataSync.awaitedIn(laptop.store), 'Alice@example.com');
      // Not the laptop's other account: that would split the data.
      expect(AppDataSync.chosenIn(laptop.store), isNull);
      addAlice();
      _exchange(phone, laptop);
      final arrived = aliceOn(laptop)!;
      expect(AppDataSync.awaitedIn(laptop.store), isNull);
      expect(AppDataSync.chosenIn(laptop.store)?.id, arrived.id);
      expect(AppDataSync.accountIn(laptop.store), isNull);
      laptop.store.accounts.markSignedIn(arrived.id);
      expect(AppDataSync.accountIn(laptop.store)?.id, arrived.id);
      // Choosing another one ends the wait.
      AppDataSync.chooseAccount(laptop.store, laptop.account);
      expect(AppDataSync.accountIn(laptop.store)?.id, laptop.account.id);
    });

    test('a pending account is refused before any connection', () async {
      addAlice();
      _exchange(phone, laptop);
      final connector = DefaultMailConnector(const _NoSecrets());
      final pending = aliceOn(laptop)!;
      await expectLater(
        connector.imap(pending),
        throwsA(isA<ImapAuthenticationException>()),
      );
      await expectLater(
        connector.smtp(pending),
        throwsA(isA<ImapAuthenticationException>()),
      );
    });
  });
}

AppliedChanges _applied(_Device from, _Device to) {
  final merged = SyncSnapshot.merge([
    SyncSnapshot(
      device: from.snapshotter.device,
      createdAt: 0,
      records: from.snapshotter.localRecords().values.toList(),
    ),
    SyncSnapshot(
      device: to.snapshotter.device,
      createdAt: 0,
      records: to.snapshotter.localRecords().values.toList(),
    ),
  ]);
  from.snapshotter.apply(merged);
  return to.snapshotter.apply(merged);
}

final class _NoSecrets implements CredentialProvider {
  const _NoSecrets();

  @override
  Future<String> passwordFor(Account account) =>
      throw StateError('never asked');
}
