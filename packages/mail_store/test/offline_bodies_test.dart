// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// "Available offline": the text of mail stored ahead of time, apart from
// whole messages, and "Free up space".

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
  late StoredMailbox inbox;
  setUp(() {
    temp = TempStore.create();
    store = temp.store;
    final account = temp.addAccount();
    inbox = store.mailboxes.replaceAll(account.id, [
      ImapMailboxInfo(encodedName: 'INBOX', delimiter: '/', attributes: {}),
    ]).single;
    store.messages.upsertSummaries(inbox.id, [
      for (var uid = 1; uid <= 5; uid++)
        MessageSummary(
          uid: uid,
          subject: 'Message $uid',
          receivedAt: DateTime.utc(2026, 10, uid),
        ),
    ]);
  });
  tearDown(() => temp.dispose());

  MessageId id(int uid) => store.messages.byUid(inbox.id, uid)!.id;

  test('a text-only body reads as a body, not as the whole message', () {
    expect(
      store.messages.saveBody(
        id(1),
        _raw('text only'),
        searchableText: 'quarterly figures',
        textOnly: true,
      ),
      isTrue,
    );
    expect(store.messages.body(id(1)), isNotNull);
    expect(store.messages.isTextOnly(id(1)), isTrue);
    expect(store.messages.fullBody(id(1)), isNull);
    expect(store.messages.search('quarterly'), hasLength(1));

    // The whole message replaces it when opened online.
    store.messages.saveBody(
      id(1),
      _raw('whole'),
      searchableText: 'quarterly figures and more',
    );
    expect(store.messages.isTextOnly(id(1)), isFalse);
    expect(utf8.decode(store.messages.fullBody(id(1))!), 'whole');
  });

  test('the text never replaces a whole message', () {
    store.messages.saveBody(id(2), _raw('whole'), searchableText: 'whole');
    expect(
      store.messages.saveBody(
        id(2),
        _raw('text'),
        searchableText: 'text',
        textOnly: true,
      ),
      isFalse,
    );
    expect(utf8.decode(store.messages.body(id(2))!), 'whole');
    expect(store.messages.isTextOnly(id(2)), isFalse);
  });

  test('the next emails without a body, newest first, since a date', () {
    store.messages.saveBody(
      id(5),
      _raw('x'),
      searchableText: '',
      textOnly: true,
    );
    final next = store.messages.withoutBody(
      inbox.id,
      since: DateTime.utc(2026, 10, 2),
      skip: {id(3)},
    );
    expect([for (final m in next) m.uid], [4, 2]);
    expect(
      store.messages.countWithoutBody([
        inbox.id,
      ], since: DateTime.utc(2026, 10, 2)),
      3,
    );
    expect(store.messages.countWithoutBody([inbox.id]), 4);
  });

  test('free up space keeps what was opened lately, and whole messages', () {
    final now = DateTime.utc(2026, 11, 29);
    for (var uid = 1; uid <= 4; uid++) {
      store.messages.saveBody(
        id(uid),
        _raw('text $uid'),
        searchableText: 'findable$uid',
        textOnly: uid != 4,
      );
    }
    store.messages.markOpened(id(1), at: now.subtract(const Duration(days: 3)));
    store.messages.markOpened(
      id(2),
      at: now.subtract(const Duration(days: 45)),
    );
    expect(store.messages.textOnlySpace(), (count: 3, bytes: 18));

    var removed = 0;
    while (true) {
      final n = store.messages.removeTextOnly(
        keepOpenedSince: now.subtract(const Duration(days: 30)),
        limit: 1,
      );
      if (n == 0) break;
      removed += n;
    }
    expect(removed, 2);
    expect(store.messages.body(id(1)), isNotNull, reason: 'opened lately');
    expect(store.messages.body(id(2)), isNull, reason: 'opened long ago');
    expect(store.messages.body(id(3)), isNull, reason: 'never opened');
    expect(store.messages.fullBody(id(4)), isNotNull, reason: 'whole');
    expect(store.messages.search('findable3'), isEmpty);
    expect(store.messages.search('findable1'), hasLength(1));
    // The emails themselves stay.
    expect(store.messages.byId(id(3)), isNotNull);
    expect(store.messages.textOnlySpace(), (count: 1, bytes: 6));
  });

  test('changes waiting for the servers, without "Send later"', () {
    final account = store.accounts.all().single;
    final now = DateTime.utc(2026, 11, 29, 12);
    store.outbox.enqueue(
      account.id,
      SetFlagsAction(
        mailboxId: inbox.id,
        uidValidity: 1,
        uids: [1],
        add: [r'\Seen'],
      ),
    );
    final retried = store.outbox.enqueue(
      account.id,
      DeleteAction(mailboxId: inbox.id, uidValidity: 1, uids: [2]),
    );
    store.outbox.retryLater(
      retried.id,
      'offline',
      now.add(const Duration(minutes: 5)),
    );
    store.outbox.enqueue(
      account.id,
      DeleteAction(mailboxId: inbox.id, uidValidity: 1, uids: [3]),
      notBefore: now.add(const Duration(days: 1)),
    );
    expect(store.outbox.waitingCount(now: now), 2);
  });
}
