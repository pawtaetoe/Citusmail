// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// One email that can't be read costs only itself: offline mail, codes and
// read receipts go on with the others.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_sync/mail_sync.dart';
import 'package:test/test.dart';

import 'support/fake_imap.dart';
import 'support/mdn_samples.dart';

Uint8List crlf(String text) => Uint8List.fromList(
  utf8.encode(text.replaceAll('\r\n', '\n').replaceAll('\n', '\r\n')),
);

Uint8List email(String subject, String type, String body) => crlf(
  'From: Ana <ana@x.example>\n'
  'Subject: $subject\n'
  'MIME-Version: 1.0\n'
  'Content-Type: $type\n'
  '\n'
  '$body\n',
);

const badImage = '<p>Hi</p><img src="cid:logo%E9.png">';

const badInvitation =
    'BEGIN:VCALENDAR\nMETHOD:REQUEST\nBEGIN:VEVENT\nUID:1\n'
    'ORGANIZER:mailto:50%off@x.example\nEND:VEVENT\nEND:VCALENDAR';

Uint8List code(String digits) => email(
  'Google Verification Code',
  'text/plain',
  'Your Google verification code is:\n\n$digits',
);

// A read receipt with an HTML part that names an image badly.
final badReport = crlf(
  'From: Ana <ana@x.example>\n'
  'Subject: Read: Hello\n'
  'MIME-Version: 1.0\n'
  'Content-Type: multipart/report; report-type=disposition-notification; '
  'boundary=b\n'
  '\n--b\nContent-Type: text/html\n\n$badImage\n--b--\n',
);

// Fails the first time a message is about to be read, after the structures.
final class _FailingLease extends SyncLease {
  _FailingLease(this.client);

  @override
  final ImapClient client;

  var _resumed = 0;

  @override
  Future<ImapClient> resume(
    String encodedName,
    int uidValidity, {
    bool readOnly = true,
  }) {
    if (++_resumed == 2) throw const FormatException('unreadable');
    return super.resume(encodedName, uidValidity, readOnly: readOnly);
  }

  @override
  void advanced() {}

  @override
  Future<bool> handOverIfWanted() async => false;

  @override
  Future<bool> renew() async => false;
}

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

  setUp(() async {
    server = await FakeImap.start();
    server.folders['Sent'] = FakeFolder(specialUse: 'Sent');
    directory = Directory.systemTemp.createTempSync('unreadable_mail_test');
    store = MailStore.open('${directory.path}/mail.db', DatabaseKey.generate());
    account = server.addAccount(store);
    engine = SyncEngine(store, server.connector());
  });

  tearDown(() async {
    await engine.dispose();
    store.close();
    await server.close();
    directory.deleteSync(recursive: true);
  });

  void arrive(Uint8List raw) =>
      server.folders['INBOX']!.add(raw: raw, date: DateTime.now().toUtc());

  StoredMailbox inbox() => store.mailboxes.inbox(account.id)!;

  String? codeOf(int uid) => store.messages.byUid(inbox().id, uid)!.code;

  for (final (name, type, body) in [
    ('image address', 'text/html', badImage),
    ('organizer address', 'text/calendar; method=REQUEST', badInvitation),
  ]) {
    test('Available offline gets past a badly encoded $name', () async {
      arrive(email('Older', 'text/plain', 'Fine.'));
      arrive(email('Bad', type, body));
      await engine.syncAccount(account.id);

      final result = await engine.prefetchText(pause: Duration.zero);

      expect(result.fetched, 2);
      expect(result.left, 0);
      expect(result.unreachable, 0);
    });
  }

  test('a code after an email with a badly encoded image is found', () async {
    final date = DateTime.now().toUtc();
    server.folders['INBOX']!.add(
      raw: email('Google Verification Code', 'text/html', badImage),
      date: date,
    );
    server.folders['INBOX']!.add(raw: code('155031'), date: date);

    await engine.syncAccount(account.id);

    expect(codeOf(2), '155031');
  });

  test('a receipt after a badly encoded report is recorded', () async {
    store.receipts.requested(account.id, 'plans-1@citusmail.test');
    arrive(badReport);
    arrive(crlf(gmailReceipt));

    await engine.syncAccount(account.id);

    expect(
      store.receipts.forMessage(account.id, 'plans-1@citusmail.test'),
      hasLength(1),
    );
  });

  test('the code reader goes on after a FormatException', () async {
    arrive(code('111111'));
    arrive(code('222222'));
    await engine.syncAccount(account.id);
    store.database.execute('UPDATE messages SET code = NULL');
    final imap = await server.connector().imap(account);

    final found = await CodeReader(store)
        .read(imap, account, lease: _FailingLease(imap));

    expect(found, 1);
    expect(codeOf(1), '');
    expect(codeOf(2), '222222');
    await imap.logout();
  });

  test('receipts are read on after a FormatException', () async {
    store.receipts.requested(account.id, 'plans-1@citusmail.test');
    arrive(crlf(gmailReceipt));
    arrive(crlf(gmailReceipt));
    await engine.syncAccount(account.id);
    store.database
      ..execute('DELETE FROM message_bodies')
      ..execute('DELETE FROM read_receipts');
    store.receipts.rereadReports(inbox().id);
    final imap = await server.connector().imap(account);

    final recorded = await ReceiptCollector(store)
        .collect(imap, account, lease: _FailingLease(imap));

    expect(recorded, 1);
    expect(store.receipts.unreadReports(inbox().id), isEmpty);
    await imap.logout();
  });
}
