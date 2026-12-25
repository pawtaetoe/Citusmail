// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// One folder or one email that can't be read never stops the rest of the
// account from syncing; a lost connection still does.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:mail_sort/mail_sort.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_sync/mail_sync.dart';
import 'package:test/test.dart';

import 'support/fake_imap.dart';
import 'support/mdn_samples.dart';

void main() {
  final skip = FakeImap.skipReason;
  if (skip != null) {
    test('needs the test certificates', () {}, skip: skip);
    return;
  }

  late FakeImap server;
  late Directory directory;
  late MailStore store;
  late Account account;
  late SyncEngine engine;
  late List<SyncFailure> failures;

  setUp(() async {
    server = await FakeImap.start(condstore: true);
    directory = Directory.systemTemp.createTempSync('bad_folder');
    store = MailStore.open('${directory.path}/mail.db', DatabaseKey.generate());
    account = server.addAccount(store);
    engine = SyncEngine(
      store,
      server.connector(),
      classifier: const HeaderRuleClassifier(),
    );
    failures = [];
    engine.events.listen((e) {
      if (e is AccountSyncFailed) failures.add(e.failure);
    });
  });

  tearDown(() async {
    await engine.dispose();
    store.close();
    await server.close();
    directory.deleteSync(recursive: true);
  });

  StoredMailbox folder(String name) => store.mailboxes
      .forAccount(account.id)
      .firstWhere((m) => m.encodedName == name);
  int count(String name) => store.messages.uids(folder(name).id).length;

  group('a folder the server refuses to open', () {
    const others = ['B', 'C', 'D', 'E', 'F'];

    setUp(() {
      server.folders['A shared'] = FakeFolder()..add();
      for (final name in others) {
        server.folders[name] = FakeFolder()..add();
      }
      server.folders['INBOX']!.add();
      server.refuseSelect.add('A shared');
    });

    test('the others sync, and it is reported', () async {
      // The second time without a fresh folder list.
      for (var i = 0; i < 2; i++) {
        final report = await engine.syncAccount(account.id);
        expect(report, isNotNull);
        expect(report!.refused.keys, [folder('A shared').id]);
        expect(report.refused.values.single.message, contains('NOPERM'));
        expect(report.mailboxes, hasLength(6));
      }
      for (final name in ['INBOX', ...others]) {
        expect(count(name), 1, reason: name);
      }
      expect(failures, isEmpty);
    });

    test('asked for alone, or the inbox: the sync fails', () async {
      await engine.syncAccount(account.id);
      final shared = folder('A shared').id;
      expect(
        await engine.syncAccount(account.id, mailboxIds: {shared}),
        isNull,
      );
      expect(failures.single.kind, SyncFailureKind.server);

      server.refuseSelect
        ..clear()
        ..add('INBOX');
      server.folders['F']!.add();
      expect(await engine.syncAccount(account.id), isNull);
      expect(failures, hasLength(2));
      expect(count('F'), 2, reason: 'the others synced');
    });

    test('a lost connection still fails the sync', () async {
      server.dropOn = (command) => command.startsWith('SELECT "C"');
      expect(await engine.syncAccount(account.id), isNull);
      expect(failures.single.kind, SyncFailureKind.network);
    });
  });

  group('an email whose structure', () {
    const part = '("TEXT" "PLAIN" NIL NIL NIL "7BIT" 2 1)';

    test('nests too deeply is stored with the others', () async {
      server.structures['deep'] = '${'(' * 70}$part${' "MIXED")' * 70}';
      server.folders['INBOX']!
        ..add(subject: 'before')
        ..add(subject: 'deep')
        ..add(subject: 'after');
      expect(await engine.syncAccount(account.id), isNotNull);
      expect(count('INBOX'), 3);
      expect(server.logins, 1);
    });

    test('can\'t be read at all is stored without it', () async {
      server.structures['odd'] = '($part \x01)';
      server.folders['INBOX']!
        ..add(subject: 'before')
        ..add(subject: 'odd')
        ..add(subject: 'after');
      server.folders['Other'] = FakeFolder()..add();
      expect(await engine.syncAccount(account.id), isNotNull);
      expect(count('INBOX'), 3);
      expect(count('Other'), 1);

      final mark = server.commands.length;
      expect(await engine.syncAccount(account.id), isNotNull);
      expect(server.since(mark, 'UID FETCH'), isEmpty, reason: 'once');
    });

    test('can\'t be read, of a code email: asked for once, the others '
        'are read', () async {
      const subject = 'Your verification code';
      void add(String subject) => server.folders['INBOX']!.add(
        raw: Uint8List.fromList(
          ascii.encode(
            'From: robin@x.example\r\n'
            'Subject: $subject\r\n'
            '\r\n'
            'Your code is 482913\r\n',
          ),
        ),
      );
      server.structures['Your login code'] = '($part \x01)';
      add(subject);
      add('Your login code');
      add(subject);
      expect(await engine.syncAccount(account.id), isNotNull);
      final inbox = folder('INBOX').id;
      final codes = [
        for (final m in server.folders['INBOX']!.messages)
          store.messages.byUid(inbox, m.uid)!.code,
      ];
      expect(codes, ['482913', '', '482913']);

      final mark = server.commands.length;
      final logins = server.logins;
      expect(await engine.syncAccount(account.id), isNotNull);
      expect(server.since(mark, 'UID FETCH'), isEmpty, reason: 'once');
      expect(server.logins, logins);
    });

    test('can\'t be read, of a read receipt: asked for once, the others '
        'are read', () async {
      const sent = 'trip-2@citusmail.test';
      store.receipts.requested(account.id, sent);
      final receipt = thunderbirdReceipt().replaceAll('\n', '\r\n');
      void add(String text) => server.folders['INBOX']!.add(
        raw: Uint8List.fromList(utf8.encode(text)),
      );
      server.structures['odd'] = '($part \x01)';
      add(receipt.replaceFirst(RegExp(r'Subject: .*\r\n'), 'Subject: odd\r\n'));
      add(receipt);
      expect(await engine.syncAccount(account.id), isNotNull);
      expect(store.receipts.forMessage(account.id, sent), isNotEmpty);

      final mark = server.commands.length;
      final logins = server.logins;
      expect(await engine.syncAccount(account.id), isNotNull);
      expect(server.since(mark, 'UID FETCH'), isEmpty, reason: 'once');
      expect(server.logins, logins);
    });

    test('is unreadable for every email: the sync fails', () async {
      server.structures['odd'] = '($part \x01)';
      for (var i = 0; i < 20; i++) {
        server.folders['INBOX']!.add(subject: 'odd');
      }
      expect(await engine.syncAccount(account.id), isNull);
      expect(failures.single.kind, SyncFailureKind.server);
      expect(server.logins, 5);
    });
  });

  test('a connection lost while a code email downloads: its code is read '
      'on the next sync', () async {
    server.folders['INBOX']!.add(
      raw: Uint8List.fromList(
        ascii.encode(
          'From: robin@x.example\r\n'
          'Subject: Your verification code\r\n'
          '\r\n'
          'Your code is 482913\r\n',
        ),
      ),
    );
    final uid = server.folders['INBOX']!.messages.single.uid;
    String? code() => store.messages.byUid(folder('INBOX').id, uid)!.code;

    var drops = 0;
    server.dropOn = (command) =>
        command.contains('BODY.PEEK[HEADER]') && drops++ == 0;
    await engine.syncAccount(account.id);
    expect(drops, greaterThan(0), reason: 'lost during the download');
    expect(code(), isNull, reason: 'not marked as read');

    expect(await engine.syncAccount(account.id), isNotNull);
    expect(code(), '482913');
  });

  test('a code email with thousands of quote marks: the sync goes on, and '
      'it is read once', () async {
    server.folders['INBOX']!.add(
      raw: Uint8List.fromList(
        ascii.encode(
          'From: robin@x.example\r\n'
          'To: alice@citusmail.test\r\n'
          'Subject: Your verification code\r\n'
          'Message-ID: <quotes@x.example>\r\n'
          '\r\n'
          '${'>' * 8000} Your code is 482913\r\n',
        ),
      ),
    );
    expect(await engine.syncAccount(account.id), isNotNull);
    final uid = server.folders['INBOX']!.messages.single.uid;
    expect(store.messages.byUid(folder('INBOX').id, uid)!.code, '482913');

    final mark = server.commands.length;
    expect(await engine.syncAccount(account.id), isNotNull);
    expect(server.since(mark, 'UID FETCH'), isEmpty);
  });
}
