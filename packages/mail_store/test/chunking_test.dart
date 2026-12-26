// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Lists bound to SQL in parts: every item handled around the part size.

import 'dart:typed_data';

import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';
import 'package:test/test.dart';

import 'support/temp_store.dart';

// None, one, a full part and one over.
const _counts = [0, 1, 500, 501];

void main() {
  late TempStore temp;
  late MailStore store;
  late Account account;
  late StoredMailbox inbox;
  late StoredMailbox all;
  setUp(() {
    temp = TempStore.create();
    store = temp.store;
    account = temp.addAccount();
    final folders = store.mailboxes.replaceAll(account.id, [
      ImapMailboxInfo(
        encodedName: 'INBOX',
        delimiter: '/',
        attributes: const {},
      ),
      ImapMailboxInfo(
        encodedName: 'All',
        delimiter: '/',
        attributes: const {r'\All'},
      ),
    ]);
    inbox = folders.firstWhere((m) => m.isInbox);
    all = folders.firstWhere((m) => !m.isInbox);
  });
  tearDown(() => temp.dispose());

  List<MessageId> seed(StoredMailbox mailbox, int count) =>
      store.messages.upsertSummaries(mailbox.id, [
        for (var uid = 1; uid <= count; uid++)
          MessageSummary(
            uid: uid,
            messageId: 'm$uid@shop.example',
            subject: 'Order $uid',
            receivedAt: DateTime.utc(2025).add(Duration(minutes: uid)),
            hasAttachments: true,
            headers: {
              'x-files': ['file$uid'],
            },
          ),
      ]);

  int countOf(String sql) =>
      store.database.select(sql).first.columnAt(0) as int;

  for (final count in _counts) {
    group('$count messages', () {
      late List<MessageId> ids;
      late List<int> uids;
      setUp(() {
        ids = seed(inbox, count);
        uids = [for (var uid = 1; uid <= count; uid++) uid];
      });

      test('are all given a section when stored', () {
        expect(
          countOf("SELECT count(*) FROM messages WHERE section = 'general'"),
          count,
        );
      });

      test('are all pinned when flagged', () {
        store.messages.updateFlags(inbox.id, [
          for (final uid in uids)
            (
              uid: uid,
              flags: const MessageFlags(MessageFlags.flaggedBit),
              modSeq: null,
            ),
        ]);
        expect(
          countOf("SELECT count(*) FROM messages WHERE section = 'pinned'"),
          count,
        );
      });

      test('are all removed by UID', () {
        store.messages.removeUids(inbox.id, uids);
        expect(store.messages.uids(inbox.id), isEmpty);
      });

      test('come back whole from a snapshot', () {
        final snapshot = store.messages.snapshot(ids);
        store.messages.removeUids(inbox.id, uids);
        final back = store.messages.restore(snapshot);
        expect(back.keys, unorderedEquals(ids));
        expect(store.messages.uids(inbox.id), uids);
        expect(countOf('SELECT count(*) FROM message_search'), count);
      });

      test('all have their copies found', () {
        seed(all, count);
        final originals = [for (final id in ids) store.messages.byId(id)!];
        expect(store.messages.copiesOf(originals), hasLength(count));
      });

      test('are all listed with their files', () {
        final listed = store.messages.withAttachments(
          header: 'x-files',
          limit: 1000,
        );
        expect(
          {for (final row in listed) row.message.uid: row.files},
          {
            for (final uid in uids) uid: ['file$uid'],
          },
        );
      });

      test('all give their vector texts and vectors', () {
        store.vectors.save([
          for (final id in ids)
            (id: id, model: 'm/1', fromBody: false, vector: Int8List(256)),
        ]);
        expect(store.vectors.texts(ids), hasLength(count));
        expect(store.vectors.of(ids, model: 'm/1'), hasLength(count));
      });
    });

    test('$count queued entries are all rescheduled', () {
      final later = DateTime.utc(2027);
      final entries = [
        for (var i = 0; i < count; i++)
          store.outbox
              .enqueue(
                account.id,
                DeleteAction(mailboxId: inbox.id, uidValidity: 1, uids: [1]),
              )
              .id,
      ];
      store.outbox.reschedule(entries, later);
      expect([
        for (final e in store.outbox.all(account.id)) e.notBefore,
      ], List.filled(count, later));
    });
  }

  test('chunks keep every item in order', () {
    List<List<int>> split(int count) =>
        chunks([for (var i = 0; i < count; i++) i], 3).toList();
    expect(split(0), isEmpty);
    expect(split(1), [
      [0],
    ]);
    expect(split(3), [
      [0, 1, 2],
    ]);
    expect(split(4), [
      [0, 1, 2],
      [3],
    ]);
  });

  group('a failed entry', () {
    final now = DateTime.utc(2026, 11, 5, 8);
    final later = now.add(const Duration(minutes: 5));
    late OutboxEntry entry;
    setUp(() {
      final queued = store.outbox.enqueue(
        account.id,
        DeleteAction(mailboxId: inbox.id, uidValidity: 1, uids: [1]),
        notBefore: later,
      );
      store.outbox.markFailed(queued.id, 'refused');
      entry = store.outbox.byId(queued.id)!;
    });

    test('is stored as failed', () {
      expect(
        store.database.select('SELECT state FROM outbox WHERE id = ?', [
          entry.id,
        ]).first['state'],
        'failed',
      );
    });

    test('is not due, waiting, cancelled, held or claimed', () {
      expect(store.outbox.due(account.id, now: later), isEmpty);
      expect(store.outbox.putOff(account.id, now: now), isEmpty);
      expect(store.outbox.pendingCount(account.id), 0);
      expect(store.outbox.waitingCount(now: later), 0);
      expect(store.outbox.cancel([entry.id], now: now), isFalse);
      store.outbox.reschedule([entry.id], null);
      expect(store.outbox.byId(entry.id)!.notBefore, later);
      expect(
        store.outbox.renewClaim(entry.id, held: later, until: now),
        isFalse,
      );
      expect(store.outbox.releaseClaim(entry, held: later), isFalse);
    });

    test('is discarded', () {
      expect(store.outbox.discardFailed(entry.id), isTrue);
      expect(store.outbox.byId(entry.id), isNull);
    });

    test('is pending again when retried, and then not discarded', () {
      store.outbox.retryFailed(entry.id);
      expect(
        store.database.select('SELECT state FROM outbox WHERE id = ?', [
          entry.id,
        ]).first['state'],
        'pending',
      );
      expect(store.outbox.discardFailed(entry.id), isFalse);
      expect(store.outbox.waitingCount(now: now), 1);
    });
  });
}
