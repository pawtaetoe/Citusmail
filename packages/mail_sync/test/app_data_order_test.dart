// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// An account that arrives from another device gets its data too: what is
// for the account at once, what is for a folder once it is listed.

import 'dart:io';

import 'package:mail_appsync/mail_appsync.dart';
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
}
