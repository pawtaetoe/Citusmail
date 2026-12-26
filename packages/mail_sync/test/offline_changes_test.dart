// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Changes queued on the device when the server isn't as expected: a folder
// renamed or deleted meanwhile, a change refused for good, and one that has
// to wait while newer ones are queued.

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
  late MailStore store;
  late FakeImap server;
  late Account account;
  late SyncEngine engine;

  const bob = MailAddress(localPart: 'bob', domain: 'x.example');

  SyncEngine newEngine() => SyncEngine(
    store,
    server.connector(),
    classifier: const HeaderRuleClassifier(),
    fullSyncInterval: const Duration(hours: 1),
  );

  Future<AccountSyncReport> sync() async {
    final report = await engine.syncAccount(account.id);
    expect(report, isNotNull);
    return report!;
  }

  /// A new app start: the first sync reads the folder list again.
  Future<AccountSyncReport> restart() async {
    await engine.dispose();
    engine = newEngine();
    return sync();
  }

  setUp(() async {
    server = await FakeImap.start(condstore: true);
    server.folders['Sent'] = FakeFolder(specialUse: 'Sent');
    server.folders['Drafts'] = FakeFolder(specialUse: 'Drafts');
    server.folders['Archive'] = FakeFolder(specialUse: 'Archive');
    server.folders['Projects'] = FakeFolder();
    directory = Directory.systemTemp.createTempSync('offline_changes_test');
    store = MailStore.open('${directory.path}/mail.db', DatabaseKey.generate());
    account = server.addAccount(store);
    engine = newEngine();
    await sync();
  });

  tearDown(() async {
    await engine.dispose();
    store.close();
    await server.close();
    directory.deleteSync(recursive: true);
  });

  FakeFolder onServer(String name) => server.folders[name]!;

  StoredMailbox folder(String name) => store.mailboxes
      .forAccount(account.id)
      .firstWhere((m) => m.encodedName == name);

  List<StoredMessage> messages(String name) => store.messages.list(
    MessageQuery(mailboxIds: [folder(name).id], limit: 100),
  );

  List<int> uids(String name) => store.messages.uids(folder(name).id).toList();

  List<OutboxEntry> queue() => store.outbox.all(account.id);

  void rename(String from, String to) =>
      server.folders[to] = server.folders.remove(from)!;

  Draft draft({String subject = 'Plans', MessageId? answers}) => Draft(
    accountId: account.id,
    to: const [bob],
    subject: subject,
    body: 'Sunday?',
    answeredMessageId: answers,
  );

  /// The subjects of the messages in a folder on the server.
  List<String?> subjects(String name) => [
    for (final m in onServer(name).messages)
      const MimeParser().parse(m.raw).subject,
  ];

  /// One replay as a sync does it, [after] this long. A lost connection
  /// only stops it.
  Future<ReplayResult?> replay({Duration after = Duration.zero}) async {
    final imap = await server.connector().imap(account);
    try {
      return await OutboxReplayer(store).replay(
        imap,
        account,
        smtp: () => server.connector().smtp(account),
        now: DateTime.now().add(after),
      );
    } on MailConnectionException {
      return null;
    } finally {
      await imap.logout();
    }
  }

  /// The connection drops at the first command [matches] accepts.
  void dropOnce(bool Function(String command) matches) {
    server.dropOn = (command) {
      if (!matches(command)) return false;
      server.dropOn = null;
      return true;
    };
  }

  group('the folder of a queued message is gone', () {
    test('a draft goes to the Drafts folder of now, in place of its older '
        'copy', () async {
      DraftStore(store).close(draft(subject: 'v0'));
      await sync();
      final saved = messages('Drafts').single;
      final opened = DraftStore(store)
          .fromDraftsFolder(saved, onServer('Drafts').messages.single.raw);
      DraftStore(store).close(opened.copyWith(subject: 'v1'));
      rename('Drafts', 'Entwuerfe');

      await restart();
      expect(subjects('Entwuerfe'), ['v1']);
      expect(messages('Entwuerfe').map((m) => m.subject), ['v1']);
      expect(queue(), isEmpty);
    });

    test('without a Drafts folder, a draft waits for one', () async {
      DraftStore(store).close(draft());
      server.folders.remove('Drafts');
      await restart();
      expect(queue().single.state, OutboxState.pending);

      server.folders['Drafts'] = FakeFolder(specialUse: 'Drafts');
      await restart();
      expect(onServer('Drafts').messages, isEmpty, reason: 'once a day');
      expect((await replay(after: const Duration(days: 1)))?.completed, 1);
      expect(subjects('Drafts'), ['Plans']);
      expect(queue(), isEmpty);
    });

    test('a draft an earlier version gave up on is stored', () async {
      DraftStore(store).close(draft());
      store.outbox.markFailed(queue().single.id, 'the folder no longer exists');
      rename('Drafts', 'Entwuerfe');
      await restart();
      expect(subjects('Entwuerfe'), ['Plans']);
      expect(queue(), isEmpty);
    });

    OutboxEntry queueSend({required MailboxId? sent}) => store.outbox.enqueue(
      account.id,
      SendAction(
        from: account.email,
        recipients: [bob.address],
        sentMailboxId: sent,
      ),
      data: Uint8List.fromList(
        utf8.encode(
          'From: alice@citusmail.test\r\nTo: bob@x.example\r\n'
          'Subject: Plans\r\nMessage-ID: <sent@x>\r\n\r\nHi.\r\n',
        ),
      ),
    );

    test('a sent message is saved to the Sent folder of now', () async {
      queueSend(sent: folder('Sent').id);
      rename('Sent', 'Gesendet');
      await restart();
      expect(server.deliveredCount('sent@x'), 1);
      expect(subjects('Gesendet'), ['Plans']);
      expect(queue(), isEmpty);
    });

    test('without a Sent folder, it is only sent', () async {
      queueSend(sent: folder('Sent').id);
      server.folders.remove('Sent');
      await restart();
      expect(server.deliveredCount('sent@x'), 1);
      expect(queue(), isEmpty);
    });

    test('a message queued without a copy still gets none', () async {
      queueSend(sent: null);
      await sync();
      expect(server.deliveredCount('sent@x'), 1);
      expect(onServer('Sent').messages, isEmpty);
    });
  });

  group('a change the server refuses for good', () {
    setUp(() async {
      for (final subject in ['one', 'two', 'three']) {
        onServer('INBOX').add(subject: subject);
      }
      await sync();
    });

    /// Moves the messages [moved] of the inbox to Projects, which was
    /// deleted on another device.
    void moveToDeleted(Set<int> moved) {
      MailActions(store).move([
        for (final m in messages('INBOX'))
          if (moved.contains(m.uid)) m,
      ], folder('Projects'));
      server.folders.remove('Projects');
    }

    test('a move: the messages are back in their folder', () async {
      moveToDeleted({1, 2});
      expect(uids('INBOX'), [3]);
      final report = await sync();
      expect(report.replay.failed, 1);
      expect(uids('INBOX'), unorderedEquals([1, 2, 3]));
      expect(queue(), isEmpty);
      expect(
        report.mailboxes[folder('INBOX').id]!.backfilled,
        0,
        reason: 'rules would look at the whole folder again',
      );
    });

    test('also one an earlier version gave up on', () async {
      MailActions(store).delete(messages('INBOX'));
      store.outbox.markFailed(queue().single.id, 'NO [NOPERM] no');
      await sync();
      expect(uids('INBOX'), unorderedEquals([1, 2, 3]));
      expect(queue(), isEmpty);
    });

    test('a flag: it is as on the server again', () async {
      server.refuse = (c) => c.startsWith('UID STORE') ? '[NOPERM] no' : null;
      MailActions(store).markRead(messages('INBOX'));
      await sync();
      expect(messages('INBOX').map((m) => m.flags.seen), [false, false, false]);
      expect(queue(), isEmpty);
    });

    test('messages with a newer move waiting stay away', () async {
      moveToDeleted({1, 2});
      store.outbox.enqueue(
        account.id,
        DeleteAction(
          mailboxId: folder('INBOX').id,
          uidValidity: 1,
          uids: const [1],
        ),
        notBefore: DateTime.now().add(const Duration(hours: 1)),
      );
      await sync();
      expect(uids('INBOX'), unorderedEquals([2, 3]));
      expect(queue().single.action, isA<DeleteAction>());
    });

    test('a flag waiting (a reply sent later) keeps none away', () async {
      final original = messages('INBOX').firstWhere((m) => m.uid == 1);
      Sender(store).schedule(
        draft(answers: original.id),
        DateTime.now().add(const Duration(days: 3)),
      );
      moveToDeleted({1});
      await sync();
      expect(uids('INBOX'), unorderedEquals([1, 2, 3]));
      expect(queue().map((e) => e.action), [
        isA<SendAction>(),
        isA<SetFlagsAction>(),
      ]);
    });

    test('a flag refused, with a newer one waiting: that one shows', () async {
      server.refuse = (c) => c.startsWith('UID STORE') ? '[NOPERM] no' : null;
      final actions = MailActions(store);
      actions.markFlagged(messages('INBOX'));
      store.outbox.enqueue(
        account.id,
        SetFlagsAction(
          mailboxId: folder('INBOX').id,
          uidValidity: 1,
          uids: const [1],
          add: const [r'\Flagged'],
        ),
        notBefore: DateTime.now().add(const Duration(hours: 1)),
      );
      await sync();
      expect(
        {for (final m in messages('INBOX')) m.uid: m.flags.flagged},
        {1: true, 2: false, 3: false},
      );
    });

    test('a flag, on a message then deleted for good: it stays away '
        '(no UIDPLUS)', () async {
      server.uidPlus = false;
      server.folders['Trash'] = FakeFolder(specialUse: 'Trash')
        ..add(subject: 'four')
        ..add(subject: 'five');
      await restart();
      server.refuse = (c) => c.startsWith('UID STORE') && c.contains('Flagged')
          ? '[NOPERM] no'
          : null;
      final trash = messages('Trash');
      MailActions(store).markFlagged(trash);
      MailActions(store).delete([trash.firstWhere((m) => m.uid == 1)]);
      final report = await sync();
      expect((report.replay.failed, report.replay.completed), (1, 1));
      expect(
        {for (final m in messages('Trash')) m.uid: m.flags.flagged},
        {2: false},
      );
      expect(queue(), isEmpty);
    });

    test('its folder was reset: the change is dropped', () async {
      moveToDeleted({1});
      final inbox = onServer('INBOX')..uidValidity = 2;
      inbox.messages.removeWhere((m) => m.uid == 2);
      await sync();
      expect(uids('INBOX'), unorderedEquals([1, 3]));
      expect(queue(), isEmpty);
    });

    test('its folder is gone: the change is dropped', () async {
      onServer('Projects').add(subject: 'four');
      await sync();
      MailActions(store).delete(messages('Projects'));
      server.folders.remove('Projects');
      await restart();
      expect(queue(), isEmpty);
    });

    test('its folder can\'t be opened: the rest syncs, and it is asked for '
        'again', () async {
      onServer('Projects').add(subject: 'four');
      await sync();
      MailActions(store).delete(messages('Projects'));
      server.refuseSelect.add('Projects');
      onServer('INBOX').add(subject: 'new');
      await restart(); // A connection without the folder open.
      expect(uids('INBOX'), hasLength(4));
      expect(queue().single.state, OutboxState.failed);

      server.refuseSelect.clear();
      await sync();
      expect(messages('Projects').single.subject, 'four');
      expect(queue(), isEmpty);
    });
  });

  group('a change was put off', () {
    const later = Duration(minutes: 1);
    late FakeMessage message;

    setUp(() async {
      message = onServer('INBOX').add(subject: 'one');
      onServer('INBOX').add(subject: 'two');
      await sync();
    });

    List<StoredMessage> only(int uid) => [
      for (final m in messages('INBOX'))
        if (m.uid == uid) m,
    ];

    test('read, then unread: it ends as unread', () async {
      final actions = MailActions(store);
      actions.markRead(only(1));
      dropOnce((c) => c.startsWith('UID STORE'));
      expect(await replay(), isNull);
      actions.markRead(only(1), read: false);

      expect((await replay())?.completed, 0);
      expect((await replay(after: later))?.completed, 2);
      expect(message.flags, isEmpty);
      await sync();
      expect(only(1).single.flags.seen, isFalse);
      expect(queue(), isEmpty);
    });

    test('refused for now, with the newer one in the same replay', () async {
      final actions = MailActions(store);
      actions.markRead(only(1));
      actions.markRead(only(1), read: false);
      var refused = false;
      server.refuse = (c) {
        if (refused || !c.startsWith('UID STORE')) return null;
        refused = true;
        return '[INUSE] try again';
      };

      final first = await replay();
      expect((first?.deferred, first?.completed), (1, 0));
      expect((await replay(after: later))?.completed, 2);
      expect(message.flags, isEmpty);
    });

    test('read, then archived: it arrives read', () async {
      final actions = MailActions(store);
      actions.markRead(only(1));
      dropOnce((c) => c.startsWith('UID STORE'));
      expect(await replay(), isNull);
      actions.move(only(1), folder('Archive'));

      await replay();
      expect(onServer('Archive').messages, isEmpty);
      await replay(after: later);
      expect(onServer('Archive').messages.single.flags, {r'\Seen'});
      expect(queue(), isEmpty);
    });

    test('what waits behind it isn\'t overtaken either', () async {
      final actions = MailActions(store);
      actions.markRead(only(1));
      dropOnce((c) => c.startsWith('UID STORE'));
      expect(await replay(), isNull);
      actions.markFlagged(messages('INBOX')); // Behind the first.
      actions.markFlagged(only(2), flagged: false); // Behind the second.

      expect((await replay())?.completed, 0);
      expect((await replay(after: later))?.completed, 3);
      expect(onServer('INBOX').messages.map((m) => m.flags), [
        {r'\Seen', r'\Flagged'},
        isEmpty,
      ]);
    });

    test('other messages of the folder don\'t wait', () async {
      final actions = MailActions(store);
      actions.markRead(only(1));
      dropOnce((c) => c.startsWith('UID STORE'));
      expect(await replay(), isNull);
      actions.markRead(only(2));

      expect((await replay())?.completed, 1);
      expect(onServer('INBOX').messages.last.flags, {r'\Seen'});
    });

    test('one only held, not tried, holds nothing back', () async {
      Sender(store).schedule(
        draft(answers: only(1).single.id),
        DateTime.now().add(const Duration(days: 3)),
      );
      MailActions(store).move(only(1), folder('Archive'));
      expect((await replay())?.completed, 1);
      expect(onServer('Archive').messages, hasLength(1));
    });

    test('an older one that comes due meanwhile goes ahead of it', () async {
      final now = DateTime.now();
      store.outbox.enqueue(
        account.id,
        SetFlagsAction(
          mailboxId: folder('INBOX').id,
          uidValidity: 1,
          uids: const [1],
          add: const [r'\Answered'],
        ),
        notBefore: now.add(const Duration(seconds: 10)),
      );
      MailActions(store).move(only(1), folder('Archive'));
      dropOnce((c) => c.startsWith('UID MOVE'));
      expect(await replay(), isNull);

      final due = await replay(after: const Duration(seconds: 15));
      expect(due?.completed, 1);
      await replay(after: later);
      expect(onServer('Archive').messages.single.flags, {r'\Answered'});
    });

    group('a draft, stored just before the connection was lost', () {
      late Draft opened;

      setUp(() async {
        final drafts = DraftStore(store);
        drafts.close(draft(subject: 'v0'));
        await sync();
        Draft open(String subject) {
          final m = messages('Drafts').firstWhere((m) => m.subject == subject);
          return drafts.fromDraftsFolder(
            m,
            onServer('Drafts').messages.firstWhere((s) => s.uid == m.uid).raw,
          );
        }

        drafts.close(open('v0').copyWith(subject: 'v1'));
        // While it removes the older copy.
        dropOnce(
          (c) =>
              c.startsWith('SELECT "Drafts"') &&
              onServer('Drafts').messages.length == 2,
        );
        expect(await replay(), isNull);
        expect(subjects('Drafts'), ['v0', 'v1']);
        await sync();
        opened = open('v1');
      });

      test('sent: it goes out at once, and no copy comes back', () async {
        Sender(store, undoDelay: Duration.zero).send(opened);
        await replay();
        expect(server.delivered, hasLength(1));

        await replay(after: later);
        expect(subjects('Drafts'), isEmpty);
        expect(queue(), isEmpty);
      });

      test('edited again: only the newest is left', () async {
        DraftStore(store).close(opened.copyWith(subject: 'v2'));
        await replay();
        await replay(after: later);
        expect(subjects('Drafts'), ['v2']);
        expect(queue(), isEmpty);
      });
    });
  });
}
