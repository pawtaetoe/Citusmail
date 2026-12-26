// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// A message goes out once, and trouble with sending stays with sending:
// several engines on one store, a crash or a slow server in the middle, a
// login the SMTP server refuses, and a connection lost before the server
// confirmed the message.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:mail_compose/mail_compose.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_sort/mail_sort.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_sync/mail_sync.dart';
import 'package:test/test.dart';

import 'support/fake_imap.dart';

void main() {
  final skip = FakeImap.skipReason;
  if (skip != null) {
    test('needs the test certificates', () {}, skip: skip);
    return;
  }

  late Directory directory;
  late DatabaseKey key;
  late MailStore store;
  late FakeImap server;
  late Account account;
  final engines = <SyncEngine>[];

  SyncEngine engine(MailStore on) {
    final engine = SyncEngine(
      on,
      server.connector(),
      classifier: const HeaderRuleClassifier(),
      fullSyncInterval: const Duration(hours: 1),
      changeDelay: const Duration(milliseconds: 5),
    );
    engines.add(engine);
    return engine;
  }

  /// The store as another window or the background check opens it.
  MailStore openAgain() {
    final other = MailStore.open('${directory.path}/mail.db', key);
    addTearDown(other.close);
    return other;
  }

  setUp(() async {
    server = await FakeImap.start();
    server.folders['Sent'] = FakeFolder(specialUse: 'Sent');
    directory = Directory.systemTemp.createTempSync('sending_once_test');
    key = DatabaseKey.generate();
    store = MailStore.open('${directory.path}/mail.db', key);
    account = server.addAccount(store);
    expect(await engine(store).syncAccount(account.id), isNotNull);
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

  StoredMailbox folder(String name) => store.mailboxes
      .forAccount(account.id)
      .firstWhere((m) => m.encodedName == name);

  List<StoredMessage> inbox() => store.messages.list(
    MessageQuery(mailboxIds: [folder('INBOX').id], limit: 100),
  );

  OutboxEntry queueSend(String id, {DateTime? at}) => store.outbox.enqueue(
    account.id,
    SendAction(
      from: account.email,
      recipients: const ['bob@x.example'],
      sentMailboxId: folder('Sent').id,
    ),
    data: Uint8List.fromList(
      utf8.encode(
        'From: alice@citusmail.test\r\nTo: bob@x.example\r\n'
        'Subject: $id\r\nMessage-ID: <$id>\r\n\r\nHi.\r\n',
      ),
    ),
    notBefore: at,
  );

  OutboxEntry only() => store.outbox.sends().single;

  Future<void> until(bool Function() done, {required String reason}) async {
    final end = DateTime.now().add(const Duration(seconds: 10));
    while (!done()) {
      if (DateTime.now().isAfter(end)) fail('timed out: $reason');
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
  }

  /// One replay as a sync does it, by an engine of its own.
  Future<ReplayResult> replay({DateTime? now, OutboxReplayer? replayer}) async {
    final imap = await server.connector().imap(account);
    try {
      return await (replayer ?? OutboxReplayer(store)).replay(
        imap,
        account,
        smtp: () => server.connector().smtp(account),
        now: now,
      );
    } finally {
      await imap.logout();
    }
  }

  group('several engines on one store', () {
    test('one syncs while another is sending: sent once', () async {
      final app = engine(store), background = engine(openAgain());
      final confirm = Completer<void>();
      server.confirmAfter = confirm.future;
      queueSend('two@x');
      final sending = background.syncAccount(account.id);
      await until(() => server.delivered.isNotEmpty, reason: 'sending');
      var synced = false;
      final sync = app
          .syncAccount(account.id)
          .whenComplete(() => synced = true);
      await until(
        () => synced || server.delivered.length > 1,
        reason: 'synced without waiting for the send',
      );
      confirm.complete();
      expect(await sync, isNotNull);
      expect(await sending, isNotNull);
      expect(server.deliveredCount('two@x'), 1);
      expect(store.outbox.sends(), isEmpty);
    });

    test(
      'a message scheduled for the same moment in both: sent once',
      () async {
        server.latency = const Duration(milliseconds: 10);
        queueSend(
          'timer@x',
          at: DateTime.now().add(const Duration(seconds: 1)),
        );
        engine(store).start();
        engine(openAgain()).start();
        await until(() => store.outbox.sends().isEmpty, reason: 'sent');
        expect(server.deliveredCount('timer@x'), 1);
      },
    );

    test('it can\'t be taken back while it is sent', () async {
      final at = DateTime.now();
      Sender(store).schedule(
        Draft(
          accountId: account.id,
          to: const [MailAddress(localPart: 'bob', domain: 'x.example')],
          subject: 'Later',
          body: 'Hi.',
        ),
        at.add(const Duration(hours: 1)),
        now: at,
      );
      final confirm = Completer<void>();
      server.confirmAfter = confirm.future;
      final due = at.add(const Duration(hours: 1));
      final sending = replay(now: due);
      await until(() => server.delivered.isNotEmpty, reason: 'sending');
      final scheduled = ScheduledSends(store, Sender(store));
      expect(scheduled.cancel(scheduled.all().single, now: due), isNull);
      confirm.complete();
      expect((await sending).completed, 1);
    });

    test('a send longer than the claim keeps it', () async {
      const lease = Duration(seconds: 1);
      final confirm = Completer<void>();
      server.confirmAfter = confirm.future;
      queueSend('slow@x');
      final sending = replay(replayer: OutboxReplayer(store, sendLease: lease));
      await until(() => server.delivered.isNotEmpty, reason: 'sending');
      final other = openAgain();
      final end = DateTime.now().add(lease * 2.5);
      while (DateTime.now().isBefore(end)) {
        expect(other.outbox.due(account.id), isEmpty);
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      confirm.complete();
      expect((await sending).completed, 1);
      expect(server.deliveredCount('slow@x'), 1);
    });

    test('a send whose claim was lost is stopped, and left to the engine '
        'that has it', () async {
      const lease = Duration(milliseconds: 400);
      final never = Completer<void>();
      server.confirmAfter = never.future;
      final id = queueSend('lost@x').id;
      final sending = replay(replayer: OutboxReplayer(store, sendLease: lease));
      await until(() => server.delivered.isNotEmpty, reason: 'sending');
      // As after the device slept: the claim ran out, another took it.
      final other = openAgain();
      final later = DateTime.now().add(const Duration(hours: 1));
      final theirs = later.add(const Duration(minutes: 2));
      expect(other.outbox.claimSend(id, now: later, until: theirs), isNotNull);
      final claimed = other.outbox.byId(id)!;
      final result = await sending.timeout(
        const Duration(seconds: 5),
        onTimeout: () {
          never.complete();
          fail('still sending');
        },
      );
      expect((result.completed, result.failed, result.deferred), (0, 0, 0));
      final after = store.outbox.byId(id)!;
      expect(after.attempts, claimed.attempts);
      expect(after.notBefore, claimed.notBefore);
      expect(after.lastError, isNull);
    });

    test('after a crash in the middle, it is sent once the claim ran '
        'out', () async {
      final now = DateTime.now();
      final entry = queueSend('crash@x', at: now);
      final until = now.add(const Duration(minutes: 2));
      store.outbox.claimSend(entry.id, now: now, until: until);

      await replay(now: until.subtract(const Duration(seconds: 1)));
      expect(server.delivered, isEmpty);
      expect((await replay(now: until)).completed, 1);
      expect(server.deliveredCount('crash@x'), 1);
    });

    test('dismissed while its copy is saved: a new message stays queued '
        'and is sent', () async {
      server.latency = const Duration(milliseconds: 50);
      final sent = queueSend('first@x');
      final mark = server.commands.length;
      final saving = replay();
      await until(
        () => server.since(mark, 'APPEND').isNotEmpty,
        reason: 'saving the copy',
      );
      expect(store.outbox.dismissSent(sent.id), isTrue);
      final next = queueSend('second@x');
      await saving;
      expect(only().id, next.id);
      await replay();
      expect(server.deliveredCount('second@x'), 1);
    });

    test('both make the same change: a message queued in between stays '
        'queued', () async {
      server.folders['INBOX']!.add(subject: 'one');
      await engine(store).syncAccount(account.id);
      MailActions(store).markFlagged(inbox());
      final connections = [
        for (var i = 0; i < 2; i++) await server.connector().imap(account),
      ];
      Future<ReplayResult> replayOn(MailStore store, ImapClient imap) =>
          OutboxReplayer(
            store,
          ).replay(imap, account, smtp: () => server.connector().smtp(account));
      server.latency = const Duration(milliseconds: 50);
      final mark = server.commands.length;
      int changes() => server.since(mark, 'UID STORE').length;
      final first = replayOn(store, connections.first);
      await until(() => changes() == 1, reason: 'the first change');
      final other = replayOn(openAgain(), connections.last);
      await first;
      final next = queueSend(
        'new@x',
        at: DateTime.now().add(const Duration(hours: 1)),
      );
      await other;
      expect(changes(), 2, reason: 'both made it');
      expect(only().id, next.id);
      for (final imap in connections) {
        await imap.logout();
      }
    });

    test('offline, a sync counts one try and backs off', () async {
      queueSend('offline@x');
      final imap = await server.connector().imap(account);
      await expectLater(
        OutboxReplayer(store).replay(
          imap,
          account,
          smtp: () => throw const MailConnectionException('offline'),
        ),
        throwsA(isA<MailConnectionException>()),
      );
      await imap.logout();
      expect(only().attempts, 1);
      expect(only().lastError, 'offline');
      expect(
        only().notBefore.difference(DateTime.now()),
        lessThan(const Duration(seconds: 34)),
        reason: 'the first back-off, not the claim\'s end',
      );
    });
  });

  group('the SMTP server refuses the login', () {
    test('for good: the message failed, mail still comes in, other changes '
        'go out', () async {
      server.folders['INBOX']!.add(subject: 'old');
      final e = engine(store);
      await e.syncAccount(account.id);
      server.smtpAuth = '535 5.7.139 SMTP AUTH is disabled';
      queueSend('auth@x');
      MailActions(store).markRead(inbox());
      server.folders['INBOX']!.add(subject: 'new');

      final report = await e.syncAccount(account.id);
      expect(report?.replay.failed, 1);
      expect(inbox().map((m) => m.subject), containsAll(['old', 'new']));
      expect(server.folders['INBOX']!.messages.first.flags, {r'\Seen'});
      expect(only().state, OutboxState.failed);
      expect(only().lastError, contains('SMTP AUTH is disabled'));
    });

    test('for now: tried again later, then sent', () async {
      final e = engine(store);
      server.smtpAuth = '454 4.7.0 Temporary authentication failure';
      queueSend('auth@x');
      server.folders['INBOX']!.add(subject: 'new');

      final report = await e.syncAccount(account.id);
      expect(report?.replay.deferred, 1);
      expect(inbox(), hasLength(1));
      expect((only().state, only().attempts), (OutboxState.pending, 1));

      server.smtpAuth = '235 ok';
      await replay(now: DateTime.now().add(const Duration(minutes: 1)));
      expect(server.deliveredCount('auth@x'), 1);
      expect(store.outbox.sends(), isEmpty);
    });

    test('for now, again and again: failed after 5 tries', () async {
      server.smtpAuth = '454 4.7.0 Temporary authentication failure';
      queueSend('auth@x');
      for (var day = 0; day < 4; day++) {
        await replay(now: DateTime.now().add(Duration(days: day)));
      }
      expect((only().state, only().attempts), (OutboxState.pending, 4));
      await replay(now: DateTime.now().add(const Duration(days: 4)));
      expect((only().state, only().attempts), (OutboxState.failed, 5));
    });

    for (final (reply, state) in [
      ('535 5.7.8 no', OutboxState.failed),
      ('454 4.7.0 later', OutboxState.pending),
    ]) {
      test('several messages ask for one login ($reply)', () async {
        server.smtpAuth = reply;
        for (final id in ['a@x', 'b@x', 'c@x']) {
          queueSend(id);
        }
        await engine(store).replayNow(account.id);
        expect(server.smtpLogins, 1);
        expect(
          store.outbox.sends().map((e) => (e.state, e.attempts)),
          everyElement((state, 1)),
        );
      });
    }
  });

  group('the connection is lost before the message is confirmed', () {
    test('sent again at most 5 times in all, then failed saying so', () async {
      server.unconfirmed = 8;
      queueSend('lost@x');
      for (var day = 0; day < 8; day++) {
        try {
          await replay(now: DateTime.now().add(Duration(days: day)));
        } on SmtpUnconfirmedException {
          // Tried again.
        }
      }
      expect(server.deliveredCount('lost@x'), 5);
      expect(only().state, OutboxState.failed);
      expect(only().lastError, contains('may have been sent'));
    });

    test('the user\'s replay counts it, so the sync after it waits', () async {
      server.unconfirmed = 2;
      queueSend('lost@x');
      final e = engine(store);
      await e.replayNow(account.id);
      expect(await e.syncAccount(account.id), isNotNull);
      expect(server.deliveredCount('lost@x'), 1);
      expect((only().state, only().attempts), (OutboxState.pending, 1));
    });

    test('given up on, the messages behind it still go out', () async {
      server.unconfirmed = 1;
      final first = queueSend('lost@x');
      for (var i = 0; i < 4; i++) {
        store.outbox.retryLater(first.id, 'offline', DateTime.now());
      }
      queueSend('next@x');
      final result = await replay();
      expect((result.failed, result.completed), (1, 1));
      expect(server.deliveredCount('lost@x'), 1);
      expect(server.deliveredCount('next@x'), 1);
    });

    test('is a network failure for the account', () {
      final failure = SyncFailure.from(
        SmtpUnconfirmedException(const MailTimeoutException('no reply')),
      );
      expect(failure.kind, SyncFailureKind.network);
    });
  });
}
