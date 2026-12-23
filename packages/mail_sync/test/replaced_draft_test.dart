// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// The old server copy of a draft without a Message-ID: removed by its UID,
// and only once the newer copy is stored or sent.

import 'dart:convert';
import 'dart:io';

import 'package:mail_compose/mail_compose.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_sync/mail_sync.dart';
import 'package:test/test.dart';

import 'support/fake_mail_servers.dart';

void main() {
  final skip = fakeServersSkipReason;
  if (skip != null) {
    test('needs the test certificates', () {}, skip: skip);
    return;
  }

  late Directory directory;
  late MailStore store;
  late FakeMailServers servers;
  late Account account;
  late StoredMailbox drafts;

  final raw = utf8.encode(
    'From: alice@citusmail.test\r\nTo: bob@x.example\r\n'
    'Subject: Plans\r\n\r\nSunday?',
  );

  void addMailboxes({required bool sent}) {
    for (final box in store.mailboxes.replaceAll(account.id, [
      for (final (name, use) in [
        ('INBOX', null),
        if (sent) ('Sent', r'\Sent'),
        ('Drafts', r'\Drafts'),
      ])
        ImapMailboxInfo(encodedName: name, delimiter: '/', attributes: {?use}),
    ])) {
      store.mailboxes.saveSyncState(
        box.id,
        const MailboxSyncState(uidValidity: 1),
      );
    }
    drafts = store.mailboxes.bySpecialUse(account.id, SpecialUse.drafts)!;
  }

  setUp(() async {
    servers = await FakeMailServers.start();
    directory = Directory.systemTemp.createTempSync('replaced_draft_test');
    store = MailStore.open('${directory.path}/mail.db', DatabaseKey.generate());
    ServerSettings server(int port) => ServerSettings(
      host: 'mail.citusmail.test',
      port: port,
      security: ConnectionSecurity.implicitTls,
    );
    account = store.accounts.add(
      NewAccount(
        email: 'alice@citusmail.test',
        username: 'alice@citusmail.test',
        imap: server(993),
        smtp: server(465),
      ),
    );
    addMailboxes(sent: true);
    // Three alike: only the second is the one opened.
    servers.folders['Drafts'] = [raw, raw, raw];
    store.messages.upsertSummaries(drafts.id, [
      for (final uid in [1, 2, 3])
        MessageSummary(
          uid: uid,
          receivedAt: DateTime.utc(2026, 11),
          subject: 'Plans',
          flags: MessageFlags.fromImap([r'\Draft']),
        ),
    ]);
  });

  tearDown(() async {
    store.close();
    await servers.close();
    directory.deleteSync(recursive: true);
  });

  Draft opened() =>
      DraftStore(store)
          .fromDraftsFolder(store.messages.byUid(drafts.id, 2)!, raw);

  Future<ReplayResult> replay({Duration after = Duration.zero}) async {
    final connector = servers.connector();
    final imap = await connector.imap(account);
    try {
      return await OutboxReplayer(store).replay(
        imap,
        account,
        smtp: () => connector.smtp(account),
        now: DateTime.now().add(after),
      );
    } finally {
      await imap.logout();
    }
  }

  /// What the server was told to delete.
  List<String> deletions() => [
    for (final c in servers.imapCommands)
      if (c.startsWith('UID STORE') || c.startsWith('UID EXPUNGE')) c,
  ];

  List<int> cached() => store.messages.uids(drafts.id).toList()..sort();

  final removesOnlyTheSecond = [
    allOf(startsWith('UID STORE 2 '), contains(r'\Deleted')),
    'UID EXPUNGE 2',
  ];

  test('saved: that copy goes after the new one is stored', () async {
    final store_ = DraftStore(store);
    // Also after the app was stopped while writing.
    final kept = store_.save(opened().copyWith(body: 'Saturday?'));
    store_.close(store_.load(kept.id!)!);
    expect(cached(), [1, 2, 3], reason: 'the new copy is not stored yet');

    expect((await replay()).completed, 1);
    expect(servers.folders['Drafts'], hasLength(4));
    expect(deletions(), removesOnlyTheSecond);
    expect(cached(), [1, 3]);
  });

  test('not saved (mailbox full): the old copy stays, and the new one is '
      'tried until it is saved, rarely', () async {
    servers.refuseAppend = 'OVERQUOTA';
    DraftStore(store).close(opened().copyWith(body: 'Saturday?'));
    for (var day = 0; day < 6; day++) {
      await replay(after: Duration(days: day));
    }
    expect(store.outbox.all(account.id).single.state, OutboxState.pending);
    expect(deletions(), isEmpty);
    expect(cached(), [1, 2, 3]);

    final refused = servers.appendsRefused;
    await replay(after: const Duration(hours: 23));
    expect(servers.appendsRefused, refused, reason: 'once a day');

    servers.refuseAppend = null;
    expect((await replay(after: const Duration(days: 2))).completed, 1);
    expect(servers.folders['Drafts'], hasLength(4));
    expect(deletions(), removesOnlyTheSecond);
  });

  group('with a Message-ID', () {
    final named = utf8.encode(
      'From: alice@citusmail.test\r\nTo: bob@x.example\r\n'
      'Subject: Plans\r\nMessage-ID: <old@x.example>\r\n\r\nSunday?',
    );

    setUp(() {
      servers.folders['Drafts'] = [raw, named, raw];
      final draft = DraftStore(store)
          .fromDraftsFolder(store.messages.byUid(drafts.id, 2)!, named);
      DraftStore(store).close(draft.copyWith(body: 'Saturday?'));
    });

    test('saved: that copy goes after the new one is stored', () async {
      await replay();
      expect(servers.folders['Drafts'], hasLength(4));
      expect(deletions(), removesOnlyTheSecond);
      expect(store.outbox.all(account.id), isEmpty);
    });

    test('not saved (mailbox full): that copy stays until it is', () async {
      servers.refuseAppend = 'OVERQUOTA';
      await replay();
      expect(servers.appendsRefused, 1);
      expect(deletions(), isEmpty);

      servers.refuseAppend = null;
      await replay(after: const Duration(days: 1));
      expect(servers.folders['Drafts'], hasLength(4));
      expect(deletions(), removesOnlyTheSecond);
    });
  });

  test('a folder reset on the server: nothing is removed', () async {
    DraftStore(store).close(opened().copyWith(body: 'Saturday?'));
    servers.uidValidity = 2;
    expect((await replay()).completed, 1);
    expect(servers.folders['Drafts'], hasLength(4));
    expect(deletions(), isEmpty);
  });

  for (final sent in [true, false]) {
    test('sent (${sent ? 'with' : 'without'} a Sent folder): that copy goes '
        'after the message', () async {
      addMailboxes(sent: sent);
      final pending = Sender(store).send(opened());
      expect(pending.mailboxesByAccount[account.id], contains(drafts.id));
      await replay();
      expect(deletions(), isEmpty, reason: 'still in its undo delay');

      final connector = servers.connector();
      final imap = await connector.imap(account);
      addTearDown(imap.logout);
      await OutboxReplayer(store).replayForUser(
        account,
        smtp: () => connector.smtp(account),
        withImap: (replay) => replay(imap),
        now: DateTime.now().add(const Duration(minutes: 1)),
      );
      expect(servers.delivered, hasLength(1));
      expect(deletions(), removesOnlyTheSecond);
      expect(store.outbox.all(account.id), isEmpty);
    });
  }

  test('refused: the old copy stays, and goes once the message brought back '
      'is saved', () async {
    servers.refuse.add('bob@x.example');
    Sender(store).send(opened());
    await replay(after: const Duration(minutes: 1));
    expect(deletions(), isEmpty);

    final failed = FailedSends(store);
    final back = failed.edit(store.outbox.sends().single)!;
    DraftStore(store).close(back);
    await replay();
    expect(deletions(), removesOnlyTheSecond);
  });

  test('undone: the old copy stays', () async {
    final sender = Sender(store);
    expect(sender.undo(sender.send(opened()))!.savedCopy!.uid, 2);
    await replay(after: const Duration(minutes: 1));
    expect(deletions(), isEmpty);
  });

  test('discarded: only that copy goes, to Trash if there is one', () {
    DraftStore(store).discard(opened());
    final action = store.outbox.all(account.id).single.action as DeleteAction;
    expect(action.mailboxId, drafts.id);
    expect(action.uidValidity, 1);
    expect(action.uids, [2]);
    expect(cached(), [1, 3]);
  });

  test('from another account: a copy in the first one is not its own', () {
    final other = store.accounts.add(
      NewAccount(
        email: 'robin@citusmail.test',
        username: 'robin@citusmail.test',
        imap: account.imap,
        smtp: account.smtp,
      ),
    );
    final moved = opened().copyWith(accountId: other.id);
    expect(DraftStore(store).copyToReplace(moved), isNull);
  });
}
