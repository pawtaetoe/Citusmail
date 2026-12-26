// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Opening a folder on a connection: not again when it is open already,
// read-write for a change, and nothing is read after a UIDVALIDITY reset.

import 'dart:io';

import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_sync/mail_sync.dart';
import 'package:test/test.dart';

import 'support/fake_imap.dart';
import 'support/mdn_samples.dart';
import 'unreadable_mail_test.dart' show code, crlf;

void main() {
  final skip = FakeImap.skipReason;
  if (skip != null) {
    test('needs the test certificates', () {}, skip: skip);
    return;
  }

  late Directory directory;
  late MailStore store;
  late FakeImap server;
  late Account account;
  late SyncEngine engine;
  late ImapClient imap;

  setUp(() async {
    server = await FakeImap.start();
    directory = Directory.systemTemp.createTempSync('open_folder_test');
    store = MailStore.open('${directory.path}/mail.db', DatabaseKey.generate());
    account = server.addAccount(store);
    engine = SyncEngine(store, server.connector());
    server.folders['INBOX']!.add(
      raw: code('155031'),
      date: DateTime.now().toUtc(),
    );
    await engine.syncAccount(account.id);
    store.database.execute('DELETE FROM message_bodies');
    store.database.execute('UPDATE messages SET code = NULL');
    imap = await server.connector().imap(account);
    server.commands.clear();
  });

  tearDown(() async {
    await imap.logout();
    await engine.dispose();
    store.close();
    await server.close();
    directory.deleteSync(recursive: true);
  });

  StoredMailbox inbox() => store.mailboxes.inbox(account.id)!;

  StoredMessage message() => store.messages.byUid(inbox().id, 1)!;

  // The UIDVALIDITY on the device no longer matches the server's.
  void reset() => store.mailboxes.saveSyncState(
    inbox().id,
    const MailboxSyncState(uidValidity: 99),
  );

  Iterable<String> opened() => server.commands.where(
    (c) => c.startsWith('SELECT') || c.startsWith('EXAMINE'),
  );

  Iterable<String> fetches() =>
      server.commands.where((c) => c.startsWith('UID FETCH'));

  final readers = <String, Future<void> Function()>{
    'load': () async => MessageLoader(store).load(imap, message().id),
    'loadText': () async => MessageLoader(store).loadText(imap, message().id),
    'lookUp': () async => FileLookup(store).lookUp(imap, [message().id]),
  };

  for (final MapEntry(key: name, value: read) in readers.entries) {
    test('$name opens the folder read-only', () async {
      await read();

      expect(opened(), [startsWith('EXAMINE')]);
      expect(fetches(), isNotEmpty);
    });

    for (final readOnly in [true, false]) {
      test('$name keeps a folder open already (readOnly: $readOnly)', () async {
        await imap.select('INBOX', readOnly: readOnly);
        server.commands.clear();

        await read();

        expect(opened(), isEmpty);
      });
    }
  }

  for (final name in ['load', 'loadText']) {
    test('$name refuses a reset folder', () async {
      reset();

      await expectLater(
        readers[name]!(),
        throwsA(
          isA<BodyUnavailableException>().having(
            (e) => e.problem,
            'problem',
            BodyProblem.folderChanged,
          ),
        ),
      );
      expect(fetches(), isEmpty);
    });
  }

  test('lookUp skips a reset folder', () async {
    reset();

    await readers['lookUp']!();

    expect(fetches(), isEmpty);
  });

  test('reading ahead skips a reset folder', () async {
    reset();
    final stored = <MessageId>{};
    final skipped = <MessageId>{};

    await TextPrefetch(store)
        .fetch(imap, [message()], stored: stored, skipped: skipped);

    expect(skipped, {message().id});
    expect(stored, isEmpty);
    expect(fetches(), isEmpty);
  });

  test('the code reader leaves a reset folder for later', () async {
    reset();

    expect(await CodeReader(store).read(imap, account), 0);
    expect(message().code, isNull);
    expect(fetches(), isEmpty);
  });

  test('receipts in a reset folder stay unread', () async {
    store.receipts.requested(account.id, 'plans-1@citusmail.test');
    server.folders['INBOX']!.add(
      raw: crlf(gmailReceipt),
      date: DateTime.now().toUtc(),
    );
    await engine.syncAccount(account.id);
    store.database
      ..execute('DELETE FROM message_bodies')
      ..execute('DELETE FROM read_receipts');
    store.receipts.rereadReports(inbox().id);
    reset();
    server.commands.clear();

    expect(await ReceiptCollector(store).collect(imap, account), 0);
    expect(store.receipts.unreadReports(inbox().id), hasLength(1));
    expect(fetches(), isEmpty);
  });

  test('a change opens a folder read for viewing again, read-write', () async {
    MailActions(store).markRead([message()]);
    await imap.select('INBOX', readOnly: true);
    server.commands.clear();

    await OutboxReplayer(store)
        .replay(imap, account, smtp: () => throw StateError('no SMTP'));

    expect(opened(), [startsWith('SELECT')]);
    expect(server.commands, contains(startsWith('UID STORE 1')));
  });
}
