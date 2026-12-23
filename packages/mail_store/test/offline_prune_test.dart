// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// "Available offline" made shorter: the text stored ahead of time of the
// emails older than the new range is removed, and nothing else.

import 'dart:convert';
import 'dart:typed_data';

import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';
import 'package:test/test.dart';

import 'support/temp_store.dart';

Uint8List _raw(String text) => Uint8List.fromList(utf8.encode(text));

void main() {
  late TempStore temp;
  late MailStore store;
  late Account account;
  late StoredMailbox inbox;
  late StoredMailbox drafts;
  final now = DateTime.utc(2026, 12, 19);
  final keep = now.subtract(const Duration(days: 30));
  final cut = now.subtract(const Duration(days: 30));

  setUp(() {
    temp = TempStore.create();
    store = temp.store;
    account = temp.addAccount();
    final list = store.mailboxes.replaceAll(account.id, [
      ImapMailboxInfo(encodedName: 'INBOX', delimiter: '/', attributes: {}),
      ImapMailboxInfo(
        encodedName: 'Drafts',
        delimiter: '/',
        attributes: {r'\Drafts'},
      ),
    ]);
    inbox = list.firstWhere((m) => m.encodedName == 'INBOX');
    drafts = list.firstWhere((m) => m.encodedName == 'Drafts');
    // uid 1-3 are older than 30 days, 4-5 inside them.
    store.messages.upsertSummaries(inbox.id, [
      for (final (uid, days) in [(1, 200), (2, 90), (3, 31), (4, 20), (5, 1)])
        MessageSummary(
          uid: uid,
          subject: 'Message $uid',
          receivedAt: now.subtract(Duration(days: days)),
        ),
    ]);
    store.messages.upsertSummaries(drafts.id, [
      MessageSummary(
        uid: 1,
        subject: 'Draft',
        receivedAt: now.subtract(const Duration(days: 300)),
      ),
    ]);
  });
  tearDown(() => temp.dispose());

  MessageId id(int uid) => store.messages.byUid(inbox.id, uid)!.id;

  void saveText(MessageId id, String text) => store.messages.saveBody(
    id,
    _raw(text),
    searchableText: text,
    textOnly: true,
  );

  test('removes the text of older emails only, in steps', () {
    for (var uid = 1; uid <= 5; uid++) {
      saveText(id(uid), 'findable$uid');
    }
    var removed = 0;
    var steps = 0;
    while (true) {
      final n = store.messages.removeTextOnly(
        keepOpenedSince: keep,
        receivedBefore: cut,
        limit: 2,
      );
      if (n == 0) break;
      expect(n, lessThanOrEqualTo(2));
      removed += n;
      steps++;
    }
    expect(removed, 3);
    expect(steps, 2);
    for (final uid in [1, 2, 3]) {
      expect(store.messages.body(id(uid)), isNull, reason: 'uid $uid');
      expect(store.messages.search('findable$uid'), isEmpty);
      // The email itself (its header, for the list) stays.
      expect(store.messages.byId(id(uid))?.subject, 'Message $uid');
    }
    for (final uid in [4, 5]) {
      expect(store.messages.isTextOnly(id(uid)), isTrue, reason: 'uid $uid');
      expect(store.messages.search('findable$uid'), hasLength(1));
    }
    expect(store.messages.textOnlySpace().count, 2);
  });

  test('keeps whole messages, text opened lately, the Drafts folder, local '
      'drafts and the outbox', () {
    // A whole message (opened online) and a text opened 3 days ago.
    store.messages.saveBody(id(1), _raw('whole'), searchableText: 'whole');
    saveText(id(2), 'opened');
    store.messages.markOpened(id(2), at: now.subtract(const Duration(days: 3)));
    saveText(id(3), 'old');
    final draftMessage = store.messages.byUid(drafts.id, 1)!.id;
    saveText(draftMessage, 'draft on the server');
    final draft = store.drafts.save(
      accountId: account.id,
      content: '{"subject":"Local draft"}',
      attachments: const [],
    );
    final queued = store.outbox.enqueue(
      account.id,
      SendAction(from: 'alice@citusmail.test', recipients: ['bob@x.test']),
      data: _raw('Subject: Waiting\r\n\r\nHello'),
    );
    final failed = store.outbox.enqueue(
      account.id,
      SendAction(from: 'alice@citusmail.test', recipients: ['carol@x.test']),
      data: _raw('Subject: Failed\r\n\r\nHello'),
    );
    store.outbox.markFailed(failed.id, 'refused');

    while (store.messages.removeTextOnly(
          keepOpenedSince: keep,
          receivedBefore: cut,
        ) >
        0) {}

    expect(store.messages.body(id(3)), isNull, reason: 'old text');
    expect(utf8.decode(store.messages.fullBody(id(1))!), 'whole');
    expect(store.messages.isTextOnly(id(2)), isTrue, reason: 'opened lately');
    expect(store.messages.body(draftMessage), isNotNull, reason: 'Drafts');
    expect(store.drafts.byId(draft), isNotNull);
    expect(store.outbox.byId(queued.id), isNotNull);
    expect(store.outbox.byId(failed.id)?.state, OutboxState.failed);
  });
}
