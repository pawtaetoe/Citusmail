// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// "Available offline": the text of recent mail, downloaded ahead of time.
// Only the text/plain and text/html parts are ever asked for (with
// BODY.PEEK, in folders opened read-only): never an attachment, never the
// whole message, never \Seen. Attachments are listed from the structure
// and downloaded only when opened. Newest first, in the date range, never
// Spam or Trash, resumable, and always after the user's work.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:mail_sort/mail_sort.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_sync/mail_sync.dart';
import 'package:mail_view/mail_view.dart';
import 'package:test/test.dart';

import 'support/fake_imap.dart';
import 'support/mdn_samples.dart';

/// An email with a text and an HTML version, a PDF, an inline image and a
/// forwarded email.
Uint8List withFiles(int n, {String subject = 'Your booking'}) =>
    Uint8List.fromList(
      utf8.encode(
        [
          'From: Ana <ana@x.example>',
          'To: alice@citusmail.test',
          'Subject: $subject $n',
          'Message-ID: <files$n@x.example>',
          'MIME-Version: 1.0',
          'Content-Type: multipart/mixed; boundary="outer"',
          '',
          '--outer',
          'Content-Type: multipart/alternative; boundary="alt"',
          '',
          '--alt',
          'Content-Type: text/plain; charset=utf-8',
          '',
          'Booking reference QX7$n. See you soon.',
          '--alt',
          'Content-Type: text/html; charset=utf-8',
          '',
          '<p>Booking reference <b>QX7$n</b>. See you soon.</p>',
          '--alt--',
          '',
          '--outer',
          'Content-Type: application/pdf; name="ticket$n.pdf"',
          'Content-Disposition: attachment; filename="ticket$n.pdf"',
          'Content-Transfer-Encoding: base64',
          '',
          base64.encode(List.filled(6000, n)),
          '--outer',
          'Content-Type: image/png',
          'Content-Disposition: inline; filename="logo.png"',
          'Content-ID: <logo$n>',
          'Content-Transfer-Encoding: base64',
          '',
          base64.encode(List.filled(4000, 3)),
          '--outer',
          'Content-Type: message/rfc822',
          '',
          'From: Bob <bob@x.example>',
          'Subject: Forwarded',
          'Content-Type: text/plain',
          '',
          'The forwarded text.',
          '--outer--',
          '',
        ].join('\r\n'),
      ),
    );

Uint8List plain(int n, String subject) => Uint8List.fromList(
  utf8.encode(
    'From: Ana <ana@x.example>\r\n'
    'To: alice@citusmail.test\r\n'
    'Subject: $subject\r\n'
    'Message-ID: <plain$n@x.example>\r\n'
    'Content-Type: text/plain; charset=utf-8\r\n'
    '\r\n'
    'The whole text of $subject.\r\n',
  ),
);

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
  final engines = <SyncEngine>[];
  final taken = <ConnectionPriority>[];

  setUp(() async {
    server = await FakeImap.start(condstore: true);
    server.folders['Archive'] = FakeFolder(specialUse: 'Archive');
    server.folders['Sent'] = FakeFolder(specialUse: 'Sent');
    server.folders['Junk'] = FakeFolder(specialUse: 'Junk');
    server.folders['Trash'] = FakeFolder(specialUse: 'Trash');
    directory = Directory.systemTemp.createTempSync('text_prefetch_test');
    store = MailStore.open('${directory.path}/mail.db', DatabaseKey.generate());
    account = server.addAccount(store);
    KeepMail.setting.write(store.settings, KeepMail.everything);
    taken.clear();
  });

  tearDown(() async {
    for (final engine in engines) {
      await engine.dispose();
    }
    engines.clear();
    store.close();
    await server.close();
    directory.deleteSync(recursive: true);
  });

  SyncEngine engine({int perAccount = 4}) {
    final engine = SyncEngine(
      store,
      server.connector(),
      classifier: const HeaderRuleClassifier(),
      settings: const SyncSettings(initialWindow: 5000),
      fullSyncInterval: const Duration(hours: 1),
      changeDelay: const Duration(hours: 1),
      connections: ConnectionBudget(
        server.connector(),
        perAccount: perAccount,
        waitTimeout: const Duration(seconds: 60),
        onTaken: (_, priority, {required afterHandOver}) => taken.add(priority),
      ),
    );
    engines.add(engine);
    return engine;
  }

  StoredMessage bySubject(String subject) =>
      store.messages.search(subject).firstWhere((m) => m.subject == subject);

  test('only the text parts are fetched: no attachment, no whole message, '
      'nothing marked read', () async {
    final at = DateTime.utc(2026, 11, 20);
    for (var n = 1; n <= 3; n++) {
      server.folders['INBOX']!.add(
        raw: withFiles(n),
        date: at.add(Duration(hours: n)),
      );
    }
    final sync = engine();
    expect(await sync.syncAccount(account.id), isNotNull);
    final mark = server.commands.length;

    final result = await sync.prefetchText();
    expect(result.fetched, 3);
    expect(result.left, 0);

    final commands = server.commands.skip(mark).toList();
    // The structure, then the header and the two text parts of each.
    expect(commands, contains(contains('BODYSTRUCTURE')));
    expect(
      commands.where(
        (c) =>
            c.contains('BODY.PEEK[HEADER]') &&
            c.contains('BODY.PEEK[1.1]') &&
            c.contains('BODY.PEEK[1.2]'),
      ),
      hasLength(3),
    );
    for (final c in commands) {
      expect(c, isNot(contains('BODY.PEEK[]')), reason: 'no whole message');
      expect(c, isNot(contains('BODY[')), reason: 'only BODY.PEEK');
      expect(c, isNot(contains('RFC822')), reason: 'no whole message');
      // Parts 2 (the PDF), 3 (the image) and 4 (the forwarded email).
      expect(c, isNot(matches(RegExp(r'BODY\.PEEK\[[234]'))));
      expect(c, isNot(startsWith('UID STORE')), reason: 'no flag set');
      expect(c, isNot(startsWith('SELECT')), reason: 'read-only');
    }
    expect(commands, contains(startsWith('EXAMINE')));
    for (final m in server.folders['INBOX']!.messages) {
      expect(m.flags, isNot(contains(r'\Seen')));
    }

    final booking = bySubject('Your booking 2');
    expect(booking.flags.seen, isFalse);
    expect(store.messages.isTextOnly(booking.id), isTrue);
    expect(store.messages.fullBody(booking.id), isNull);
    final view = MessageView.parse(store.messages.body(booking.id)!);
    expect(view.body.plainText, contains('Booking reference QX72'));
    expect(view.attachments, isEmpty);
    // Searchable by its text.
    expect(store.messages.search('QX72'), [
      isA<StoredMessage>().having((m) => m.id, 'id', booking.id),
    ]);
  });

  test('attachments keep their names, types and sizes, and download only '
      'when opened', () async {
    server.folders['INBOX']!.add(raw: withFiles(7));
    final sync = engine();
    await sync.syncAccount(account.id);
    await sync.prefetchText();
    final booking = bySubject('Your booking 7');

    final files = [
      for (final v
          in store.messages.headers(booking.id)[FilePart.storedHeader] ??
              const <String>[])
        ?FilePart.decode(v),
    ];
    expect([for (final f in files) f.name], contains('ticket7.pdf'));
    final pdf = files.firstWhere((f) => f.name == 'ticket7.pdf');
    expect(pdf.mimeType, 'application/pdf');
    expect(pdf.size, closeTo(6000, 10));
    expect(
      server.commands,
      isNot(contains(contains('BODY.PEEK[]'))),
      reason: 'nothing whole yet',
    );

    // Opened (online): the whole message, as before, on the user's tier.
    final mark = server.commands.length;
    taken.clear();
    await sync.loadBody(booking.id);
    expect(
      server.commands.skip(mark),
      contains(allOf(startsWith('UID FETCH'), contains('BODY.PEEK[]'))),
    );
    expect(taken, contains(ConnectionPriority.open));
    expect(store.messages.isTextOnly(booking.id), isFalse);
    final whole = MessageView.parse(store.messages.fullBody(booking.id)!);
    expect([
      for (final a in whole.attachments) a.fileName,
    ], contains('ticket7.pdf'));
  });

  test(
    'the date range, newest first, never Spam or Trash, and it resumes',
    () async {
      final now = DateTime.utc(2026, 11, 29);
      DateTime daysAgo(int d) => now.subtract(Duration(days: d));
      server.folders['INBOX']!
        ..add(raw: plain(1, 'Inbox old'), date: daysAgo(200))
        ..add(raw: plain(2, 'Inbox recent'), date: daysAgo(10))
        ..add(raw: plain(3, 'Inbox newest'), date: daysAgo(1));
      server.folders['Archive']!.add(
        raw: plain(4, 'Archived recent'),
        date: daysAgo(5),
      );
      server.folders['Sent']!.add(
        raw: plain(5, 'Sent recent'),
        date: daysAgo(3),
      );
      server.folders['Junk']!.add(
        raw: plain(6, 'Spam recent'),
        date: daysAgo(2),
      );
      server.folders['Trash']!.add(
        raw: plain(7, 'Trash recent'),
        date: daysAgo(2),
      );
      final sync = engine();
      await sync.syncAccount(account.id);
      expect(store.messages.search('Spam recent'), isNotEmpty);

      final since = daysAgo(90);
      final first = await sync.prefetchText(since: since, max: 2);
      expect(first.fetched, 2);
      expect(first.left, 2);
      bool has(String s) => store.messages.body(bySubject(s).id) != null;
      expect(has('Inbox newest'), isTrue, reason: 'newest first');
      expect(has('Sent recent'), isTrue);
      expect(has('Archived recent'), isFalse);

      // Resumes where it stopped.
      final mark = server.commands.length;
      final rest = await sync.prefetchText(since: since);
      expect(rest.fetched, 2);
      expect(rest.left, 0);
      expect(has('Archived recent'), isTrue);
      expect(has('Inbox recent'), isTrue);
      expect(has('Inbox old'), isFalse, reason: 'before the range');
      expect(has('Spam recent'), isFalse);
      expect(has('Trash recent'), isFalse);
      expect(
        server.commands.skip(mark),
        isNot(contains(contains('"Junk"'))),
        reason: 'Spam is never opened for it',
      );
      expect(server.commands, isNot(contains(startsWith('EXAMINE Trash'))));
      expect(server.commands, isNot(contains(startsWith('EXAMINE Junk'))));

      // Nothing left: nothing asked.
      final quiet = server.commands.length;
      expect((await sync.prefetchText(since: since)).fetched, 0);
      expect(server.commands.skip(quiet), isEmpty);
    },
  );

  test('the user goes first: an opened email waits for one email of the '
      'prefetch at most', () async {
    for (var n = 1; n <= 40; n++) {
      server.folders['INBOX']!.add(
        raw: plain(n, 'Letter $n'),
        date: DateTime.utc(2026, 11, 1).add(Duration(hours: n)),
      );
    }
    server.folders['INBOX']!.add(
      raw: plain(99, 'Open me'),
      date: DateTime.utc(2026, 10, 1),
    );
    final sync = engine(perAccount: 1);
    await sync.syncAccount(account.id);
    final open = bySubject('Open me');
    server.latency = const Duration(milliseconds: 15);

    var prefetchDone = false;
    final prefetch = sync.prefetchText(pause: Duration.zero).then((r) {
      prefetchDone = true;
      return r;
    });
    // Once it is under way, the user opens an email.
    while (store.messages.textOnlySpace().count < 3) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    taken.clear();
    final clock = Stopwatch()..start();
    await sync.loadBody(open.id);
    clock.stop();
    // ignore: avoid_print
    print('opened during the prefetch in ${clock.elapsedMilliseconds} ms');
    expect(prefetchDone, isFalse, reason: 'the open did not wait for it');
    expect(taken.first, ConnectionPriority.open);
    expect(store.messages.fullBody(open.id), isNotNull);
    // One email of the prefetch (two FETCHes) and the open itself
    // (EXAMINE and FETCH), at 15 ms a reply, with room for a slow runner.
    expect(clock.elapsed, lessThan(const Duration(seconds: 2)));

    final result = await prefetch;
    expect(result.fetched, 40);
    expect(server.peakLoggedIn, 1, reason: 'within the budget');
  });

  /// An invitation: a text and an HTML version, its calendar, the same
  /// event attached as an .ics file, and an agenda PDF.
  Uint8List invitation(int n) => Uint8List.fromList(
    utf8.encode(
      [
        'From: Dana Lee <dana@northwind.example>',
        'To: alice@citusmail.test',
        'Subject: Invitation: Design review $n',
        'Message-ID: <invite$n@northwind.example>',
        'MIME-Version: 1.0',
        'Content-Type: multipart/mixed; boundary="m"',
        '',
        '--m',
        'Content-Type: multipart/alternative; boundary="a"',
        '',
        '--a',
        'Content-Type: text/plain; charset=utf-8',
        '',
        'Design review, Monday 10:00. Join: https://northwind.zoom.us/j/1',
        '--a',
        'Content-Type: text/html; charset=utf-8',
        '',
        '<p>Design review, Monday 10:00.</p>',
        '--a--',
        '',
        '--m',
        'Content-Type: text/calendar; charset=utf-8; method=REQUEST',
        '',
        'BEGIN:VCALENDAR',
        'VERSION:2.0',
        'METHOD:REQUEST',
        'BEGIN:VEVENT',
        'UID:design-review-$n@northwind.example',
        'DTSTAMP:20261120T090000Z',
        'DTSTART:20261130T100000Z',
        'DTEND:20261130T110000Z',
        'SUMMARY:Design review',
        'ORGANIZER;CN=Dana Lee:mailto:dana@northwind.example',
        'ATTENDEE;RSVP=TRUE:mailto:alice@citusmail.test',
        'END:VEVENT',
        'END:VCALENDAR',
        '--m',
        'Content-Type: application/ics; name="invite.ics"',
        'Content-Disposition: attachment; filename="invite.ics"',
        'Content-Transfer-Encoding: base64',
        '',
        base64.encode(utf8.encode('BEGIN:VCALENDAR\r\nEND:VCALENDAR\r\n')),
        '--m',
        'Content-Type: application/pdf; name="agenda.pdf"',
        'Content-Disposition: attachment; filename="agenda.pdf"',
        'Content-Transfer-Encoding: base64',
        '',
        base64.encode(List.filled(5000, 9)),
        '--m--',
        '',
      ].join('\r\n'),
    ),
  );

  test('an invitation keeps its calendar, never its attached files, and '
      'reads as an invitation', () async {
    server.folders['INBOX']!.add(raw: invitation(1));
    final sync = engine();
    await sync.syncAccount(account.id);
    final mark = server.commands.length;
    expect((await sync.prefetchText()).fetched, 1);

    final commands = server.commands.skip(mark).toList();
    expect(
      commands,
      contains(
        allOf(
          contains('BODY.PEEK[1.1]'),
          contains('BODY.PEEK[1.2]'),
          contains('BODY.PEEK[2]'),
        ),
      ),
      reason: 'the text and the calendar part',
    );
    for (final c in commands) {
      expect(c, isNot(contains('BODY.PEEK[]')));
      expect(
        c,
        isNot(matches(RegExp(r'BODY\.PEEK\[[34]'))),
        reason: 'the .ics attachment and the PDF',
      );
    }
    final invite = bySubject('Invitation: Design review 1');
    expect(store.messages.isTextOnly(invite.id), isTrue);
    final view = MessageView.parse(store.messages.body(invite.id)!);
    expect(view.invite, isNotNull);
    expect(view.invite!.summary, 'Design review');
    expect(view.invite!.method, CalendarMethod.request);
    expect(view.attachments, isEmpty);
    expect(view.body.plainText, contains('Design review, Monday 10:00.'));
  });

  test(
    'reading ahead (the Found pages, the AI features) downloads the text '
    'alone: never BODY.PEEK[], never an attachment, nothing marked read',
    () async {
      server.folders['INBOX']!
        ..add(raw: withFiles(1))
        ..add(raw: invitation(2))
        ..add(raw: withFiles(3));
      final sync = engine();
      await sync.syncAccount(account.id);
      final mark = server.commands.length;
      taken.clear();

      // What "Read receipts and bookings automatically" calls
      // (SyncWorker.loadBodyInBackground), and the Found pages' "Read
      // emails" (SyncWorker.loadText).
      await sync.loadBody(bySubject('Your booking 1').id, background: true);
      await sync.loadBody(
        bySubject('Invitation: Design review 2').id,
        background: true,
      );
      await sync.loadBody(bySubject('Your booking 3').id, textOnly: true);

      final commands = server.commands.skip(mark).toList();
      expect(commands, contains(contains('BODYSTRUCTURE')));
      for (final c in commands) {
        expect(c, isNot(contains('BODY.PEEK[]')), reason: 'no whole message');
        expect(c, isNot(contains('BODY[')), reason: 'only BODY.PEEK');
        expect(c, isNot(contains('RFC822')));
        expect(c, isNot(startsWith('UID STORE')));
        expect(c, isNot(startsWith('SELECT')));
      }
      expect(commands.where((c) => RegExp(r'BODY\.PEEK\[[234]').hasMatch(c)), [
        contains('BODY.PEEK[2]'),
      ], reason: "only the invitation's calendar part, no file");
      expect(taken, isNot(contains(ConnectionPriority.open)));
      for (final m in server.folders['INBOX']!.messages) {
        expect(m.flags, isNot(contains(r'\Seen')));
      }
      final booking = bySubject('Your booking 1');
      expect(store.messages.isTextOnly(booking.id), isTrue);
      expect(
        MessageView.parse(store.messages.body(booking.id)!).body.plainText,
        contains('QX71'),
      );
      final invite = MessageView.parse(
        store.messages.body(bySubject('Invitation: Design review 2').id)!,
      );
      expect(invite.invite?.summary, 'Design review');

      // Opened by the user: the whole message, as before.
      final opened = server.commands.length;
      await sync.loadBody(booking.id);
      expect(server.commands.skip(opened), contains(contains('BODY.PEEK[]')));
    },
  );

  test('a read receipt is read from its text and its notification part '
      'alone', () async {
    store.receipts.requested(account.id, 'trip-2@citusmail.test');
    server.folders['INBOX']!.add(
      raw: Uint8List.fromList(
        utf8.encode(thunderbirdReceipt().replaceAll('\n', '\r\n')),
      ),
    );
    final sync = engine();
    expect(await sync.syncAccount(account.id), isNotNull);
    expect(
      store.receipts.forMessage(account.id, 'trip-2@citusmail.test'),
      isNotEmpty,
    );
    for (final c in server.commands) {
      expect(c, isNot(contains('BODY.PEEK[]')));
      expect(
        c,
        isNot(contains('BODY.PEEK[3]')),
        reason: "the original's headers",
      );
    }
    expect(server.commands, contains(contains('BODY.PEEK[2]')));
  });

  test('an email whose structure can\'t be read is left out for good, and '
      'the others get their text', () async {
    server.structures['Odd'] = '(("TEXT" "PLAIN" NIL NIL NIL "7BIT" 2 1) \x01)';
    for (final (n, subject) in ['First', 'Odd', 'Third', 'Last'].indexed) {
      server.folders['INBOX']!.add(
        raw: plain(n, subject),
        date: DateTime.utc(2026, 11, 1).add(Duration(hours: n)),
      );
    }
    final sync = engine();
    expect(await sync.syncAccount(account.id), isNotNull);
    final result = await sync.prefetchText(pause: Duration.zero);
    expect(result.fetched, 3);
    expect(result.unreachable, 0);
    for (final subject in ['First', 'Third', 'Last']) {
      expect(store.messages.body(bySubject(subject).id), isNotNull);
    }

    // Also not by the next engine (each background run has its own).
    final mark = server.commands.length;
    final logins = server.logins;
    final again = await engine().prefetchText(pause: Duration.zero);
    expect((again.fetched, again.left), (0, 1));
    expect(server.commands.skip(mark), isEmpty);
    expect(server.logins, logins);
  });

  test('many emails that can\'t be read cost a few connections a run, and '
      'each run gets further', () async {
    server.structures['Odd'] = '(("TEXT" "PLAIN" NIL NIL NIL "7BIT" 2 1) \x01)';
    server.folders['INBOX']!.add(
      raw: plain(0, 'Oldest'),
      date: DateTime.utc(2026, 11, 1),
    );
    for (var n = 1; n <= 6; n++) {
      server.folders['INBOX']!.add(
        raw: plain(n, 'Odd'),
        date: DateTime.utc(2026, 11, 1).add(Duration(hours: n)),
      );
    }
    // Synced while the server answered well: a sync gives up on that many.
    final odd = server.structures.remove('Odd')!;
    final sync = engine();
    expect(await sync.syncAccount(account.id), isNotNull);
    server.structures['Odd'] = odd;

    final logins = server.logins;
    expect((await sync.prefetchText(pause: Duration.zero)).fetched, 0);
    expect(server.logins - logins, lessThanOrEqualTo(5));
    expect((await sync.prefetchText(pause: Duration.zero)).fetched, 1);
    expect(store.messages.body(bySubject('Oldest').id), isNotNull);
  });

  Future<SyncEngine> syncedWithThree() async {
    for (var n = 1; n <= 3; n++) {
      server.folders['INBOX']!.add(raw: plain(n, 'Letter $n'));
    }
    final sync = engine();
    await sync.syncAccount(account.id);
    return sync;
  }

  test('stopped within a batch: what is stored stays and counts', () async {
    final sync = await syncedWithThree();
    final result = await sync.prefetchText(
      pause: Duration.zero,
      stopped: () => store.messages.textOnlySpace().count >= 1,
    );
    expect((result.fetched, result.left), (1, 2));
    expect(result.stoppedEarly, isTrue);
    expect(result.unreachable, 0);
  });

  test('a policy that says stop after a round ends the run there', () async {
    final sync = await syncedWithThree();
    var rounds = 0;
    final result = await sync.prefetchText(
      batch: 1,
      pause: Duration.zero,
      policy: () => rounds++ == 0 ? Duration.zero : null,
    );
    expect((result.fetched, result.left), (1, 2));
    expect(result.stoppedEarly, isTrue);
  });

  test('a connection lost within a batch: what is stored counts', () async {
    final sync = await syncedWithThree();
    var texts = 0;
    server.dropOn = (command) =>
        command.contains('BODY.PEEK[HEADER]') && ++texts > 1;
    final result = await sync.prefetchText(pause: Duration.zero);
    expect((result.fetched, result.left), (1, 2));
    expect(result.stoppedEarly, isFalse);
    expect(result.unreachable, 1);
  });

  test('offline, it stores nothing and says what is left', () async {
    server.folders['INBOX']!.add(raw: plain(1, 'Hello'));
    final sync = engine();
    await sync.syncAccount(account.id);
    server.dropOn = (_) => true;
    final result = await sync.prefetchText();
    expect(result.fetched, 0);
    expect(result.left, 1);
    expect(result.unreachable, 1);
  });
}
