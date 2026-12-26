// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// An account that arrives from another device gets its data too: what is
// for the account at once, what is for a folder once it is listed.

import 'dart:convert';
import 'dart:io';

import 'package:mail_appsync/mail_appsync.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_sort/mail_sort.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_sync/mail_sync.dart';
import 'package:test/test.dart';

import 'support/fake_imap.dart';

final class _Code implements SyncCodeProvider {
  final _code = SyncCode.generate().toString();

  @override
  Future<String?> syncCode() async => _code;
}

void main() {
  final skip = FakeImap.skipReason;
  if (skip != null) {
    test('needs the test certificates', () {}, skip: skip);
    return;
  }

  late FakeImap server;
  late Directory directory;
  late MailStore phone;
  late MailStore laptop;
  late SyncEngine phoneEngine;
  late SyncEngine laptopEngine;
  final code = _Code();

  setUp(() async {
    server = await FakeImap.start(condstore: true);
    directory = Directory.systemTemp.createTempSync('app_data_order');
    MailStore open(String name) =>
        MailStore.open('${directory.path}/$name.db', DatabaseKey.generate());
    SyncEngine engine(MailStore store) => SyncEngine(
      store,
      server.connector(),
      classifier: const HeaderRuleClassifier(),
    );
    phone = open('phone');
    laptop = open('laptop');
    phoneEngine = engine(phone);
    laptopEngine = engine(laptop);
  });

  tearDown(() async {
    await phoneEngine.dispose();
    await laptopEngine.dispose();
    phone.close();
    laptop.close();
    await server.close();
    directory.deleteSync(recursive: true);
  });

  Future<AppDataSyncReport> exchange(MailStore store, Account account) async {
    final imap = await server.connector().imap(account);
    try {
      return (await AppDataSync(store, code).run(imap, account))!;
    } finally {
      await imap.close();
    }
  }

  test('an awaited account that is removed later is not waited for', () async {
    AppDataSync.awaitAccount(phone, 'work@citusmail.test');
    final work = server.addAccount(phone, email: 'work@citusmail.test');
    final other = server.addAccount(phone);
    await phoneEngine.syncAccount(work.id);
    await exchange(phone, work);
    phone.accounts.remove(work.id);
    expect(AppDataSync.awaitedIn(phone), isNull);
    expect(AppDataSync.accountIn(phone)?.id, other.id);
  });

  test('its unsubscribes, sign-off defaults and folder rules', () async {
    final account = server.addAccount(phone);
    final work = server.addAccount(phone, email: 'work@citusmail.test');
    await phoneEngine.syncAccount(account.id);
    await phoneEngine.syncAccount(work.id);
    final at = DateTime.utc(2026, 10, 20, 9);
    phone.unsubscriptions.record(
      accountId: work.id,
      listKey: 'list:weekly.shop.example',
      listName: 'Shop Weekly',
      kind: UnsubscribeKind.oneClick,
      now: at,
    );
    phone.signOffs.setDefaults(
      work.email,
      SignOffDefaults(repliesSameAsNew: false, changedAt: at),
    );
    phone.folderRules.add(
      accountId: work.id,
      mailboxId: phone.mailboxes.inbox(work.id)!.id,
      field: RuleField.fromDomain,
      value: 'shop.example',
      now: at,
    );
    await exchange(phone, account);

    final same = server.addAccount(laptop);
    await laptopEngine.syncAccount(same.id);
    await exchange(laptop, same);
    final arrived = laptop.accounts.all().singleWhere(
      (a) => a.email == work.email,
    );
    expect(arrived.needsSignIn, isTrue);
    expect(laptop.unsubscriptions.forAccount(arrived.id), hasLength(1));
    expect(laptop.signOffs.defaultsFor(work.email).changedAt, at);
    expect(
      laptop.folderRules.forAccount(arrived.id),
      isEmpty,
      reason: 'its folders are not known yet',
    );

    laptop.accounts.setSignIn(arrived.id);
    laptop.accounts.markSignedIn(arrived.id);
    await laptopEngine.syncAccount(arrived.id);
    await exchange(laptop, same);
    expect(
      laptop.folderRules.forAccount(arrived.id).single.value,
      'shop.example',
    );

    // Then nothing is downloaded again.
    final mark = server.commands.length;
    await exchange(laptop, same);
    expect(server.since(mark, 'UID'), isEmpty);
  });

  group('an exchange stopped part way is finished by the next', () {
    late Account onLaptop;

    setUp(() async {
      final onPhone = server.addAccount(phone);
      await phoneEngine.syncAccount(onPhone.id);
      onLaptop = server.addAccount(laptop);
      await laptopEngine.syncAccount(onLaptop.id);
      await exchange(laptop, onLaptop);
      phone.blocks.block(BlockKind.domain, 'phone.example');
      await exchange(phone, onPhone);
      await exchange(laptop, onLaptop);
      // A removal: once applied, it keeps the phone's name, so what the
      // laptop publishes doesn't depend on the random device ids.
      phone.blocks.unblock(phone.blocks.all().single.id);
      await exchange(phone, onPhone);
      laptop.blocks.block(BlockKind.domain, 'laptop.example');
    });

    // The connection drops at the [nth] [command] of the laptop's exchange.
    Future<void> stopped(String command, {int nth = 1}) async {
      var seen = 0;
      server.dropOn = (line) => line.startsWith(command) && ++seen == nth;
      await expectLater(
        exchange(laptop, onLaptop),
        throwsA(isA<MailConnectionException>()),
      );
      server.dropOn = null;
    }

    String? published() =>
        AppDataSync.publishedSetting.readOrNull(laptop.settings);
    String? exchanged() =>
        AppDataSync.exchangedSetting.readOrNull(laptop.settings);
    AppDataSyncStatus statusIn() => AppDataSync.statusIn(laptop)!;
    Set<String> blocked() => {for (final b in laptop.blocks.all()) b.value};
    const unapplied = {'phone.example', 'laptop.example'};
    const applied = {'laptop.example'};

    // The laptop's snapshots in the folder.
    int stored() {
      final me = AppDataSnapshotter(laptop).device;
      return server.folders.entries
          .singleWhere((f) => f.key.contains(StoredMailbox.appDataName))
          .value
          .messages
          .where((m) => latin1.decode(m.raw).contains(me))
          .length;
    }

    // Where each stop leaves the laptop, and what the next exchange does.
    for (final stop in [
      (
        at: 'before reading',
        command: 'UID FETCH',
        nth: 1,
        applied: false,
        stored: 1,
        published: false,
        republishes: true,
      ),
      (
        at: 'before publishing',
        command: 'APPEND',
        nth: 1,
        applied: true,
        stored: 1,
        published: false,
        republishes: true,
      ),
      (
        at: 'before removing the old snapshot',
        command: 'UID STORE',
        nth: 1,
        applied: true,
        stored: 2,
        published: false,
        republishes: true,
      ),
      (
        at: 'after publishing',
        command: 'STATUS',
        nth: 2,
        applied: true,
        stored: 1,
        published: true,
        republishes: false,
      ),
      (
        at: 'during the clean-up',
        command: 'UID SEARCH',
        nth: 3,
        applied: true,
        stored: 1,
        published: true,
        republishes: false,
      ),
    ]) {
      test(stop.at, () async {
        final publishedBefore = published();
        final exchangedBefore = exchanged();
        final statusBefore = statusIn().at;

        await stopped(stop.command, nth: stop.nth);

        expect(blocked(), stop.applied ? applied : unapplied);
        expect(stored(), stop.stored);
        expect(published() != publishedBefore, stop.published);
        expect(exchanged(), exchangedBefore);
        expect(statusIn().at, statusBefore);

        final report = await exchange(laptop, onLaptop);
        expect(report.published, stop.republishes);
        expect(blocked(), applied);
        expect(stored(), 1);
        expect(exchanged(), isNot(exchangedBefore));
        expect(statusIn().at, isNot(statusBefore));
      });
    }
  });

  group('what changes during an exchange is in the next one', () {
    late Account onPhone;
    late Account onLaptop;

    setUp(() async {
      onPhone = server.addAccount(phone);
      await phoneEngine.syncAccount(onPhone.id);
      onLaptop = server.addAccount(laptop);
      await laptopEngine.syncAccount(onLaptop.id);
    });

    // Runs [change] once, as the server gets the next [command].
    void during(String command, void Function() change) {
      var done = false;
      server.dropOn = (line) {
        if (!done && line.startsWith(command)) {
          done = true;
          change();
        }
        return false;
      };
    }

    Future<void> expectQuiet() async {
      final mark = server.commands.length;
      await exchange(laptop, onLaptop);
      expect(server.since(mark, 'UID'), isEmpty);
      expect(server.since(mark, 'APPEND'), isEmpty);
    }

    FakeFolder dataFolder() => server.folders.entries
        .singleWhere((f) => f.key.contains(StoredMailbox.appDataName))
        .value;

    for (final uidPlus in [true, false]) {
      for (final command in ['APPEND', 'STATUS', 'UID SEARCH']) {
        test('another device\'s snapshot, at $command '
            '${uidPlus ? 'with' : 'without'} UIDPLUS', () async {
          server.uidPlus = uidPlus;
          phone.blocks.block(BlockKind.domain, 'spam.example');
          await exchange(phone, onPhone);
          final folder = dataFolder();
          final snapshot = folder.messages.single;
          folder.remove(snapshot.uid);

          // Once the laptop has read the folder.
          during('UID SEARCH', () {
            during(command, () => folder.add(raw: snapshot.raw));
          });
          await exchange(laptop, onLaptop);
          expect(folder.messages, hasLength(2));

          await exchange(laptop, onLaptop);
          expect(laptop.blocks.all().single.value, 'spam.example');
          await expectQuiet();
        });
      }
    }

    test('a change on this device', () async {
      during(
        'APPEND',
        () => laptop.blocks.block(BlockKind.domain, 'spam.example'),
      );
      await exchange(laptop, onLaptop);
      expect((await exchange(laptop, onLaptop)).published, isTrue);
      await expectQuiet();
      await exchange(phone, onPhone);
      expect(phone.blocks.all().single.value, 'spam.example');
    });

    test('without UIDPLUS, snapshots replaced are not read again, and two '
        'devices come to rest', () async {
      server.uidPlus = false;
      for (var n = 1; n <= 4; n++) {
        laptop.blocks.block(BlockKind.domain, 'spam$n.example');
        await exchange(laptop, onLaptop);
      }
      final live = [
        for (final m in dataFolder().messages)
          if (!m.flags.contains(r'\Deleted')) m.uid,
      ];
      expect(live, hasLength(1));
      final mark = server.commands.length;
      await exchange(phone, onPhone);
      expect(phone.blocks.all(), hasLength(4));
      expect(
        server.since(mark, 'UID FETCH').single,
        startsWith('UID FETCH ${live.single} '),
      );

      await exchange(laptop, onLaptop);
      await exchange(phone, onPhone);
      final quiet = server.commands.length;
      await exchange(laptop, onLaptop);
      await exchange(phone, onPhone);
      expect(server.since(quiet, 'UID'), isEmpty);
      expect(server.since(quiet, 'APPEND'), isEmpty);
    });

    test('without UIDPLUS a new snapshot is stored once', () async {
      server.uidPlus = false;
      await exchange(laptop, onLaptop);
      laptop.blocks.block(BlockKind.domain, 'spam.example');
      expect((await exchange(laptop, onLaptop)).published, isTrue);
      await expectQuiet();
    });
  });
}
