// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// "Available offline" made shorter: the downloaded text of the emails
// older than the new range is removed once, and nothing else.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:citusmail/src/services/embedding_model.dart';
import 'package:citusmail/src/services/offline_mail.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_sync/mail_sync.dart';

Uint8List _raw(String text) => Uint8List.fromList(utf8.encode(text));

void main() {
  final now = DateTime.utc(2026, 12, 19, 12);
  late Directory directory;
  late MailStore store;
  late Account account;
  late StoredMailbox inbox;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('citusmail_prune_test');
    store = MailStore.open('${directory.path}/mail.db', DatabaseKey.generate());
    account = store.accounts.add(
      NewAccount(
        email: 'alice@citusmail.test',
        username: 'alice@citusmail.test',
        imap: ServerSettings(
          host: 'mail.citusmail.test',
          port: 993,
          security: ConnectionSecurity.implicitTls,
        ),
        smtp: ServerSettings(
          host: 'mail.citusmail.test',
          port: 465,
          security: ConnectionSecurity.implicitTls,
        ),
      ),
    );
    inbox = store.mailboxes.replaceAll(account.id, [
      ImapMailboxInfo(encodedName: 'INBOX', delimiter: '/', attributes: {}),
    ]).single;
    // Received 300, 200, 60, 20 and 1 days ago, each with its text.
    final ages = [300, 200, 60, 20, 1];
    store.messages.upsertSummaries(inbox.id, [
      for (var i = 0; i < ages.length; i++)
        MessageSummary(
          uid: i + 1,
          subject: 'Message ${i + 1}',
          receivedAt: now.subtract(Duration(days: ages[i])),
        ),
    ]);
    for (var uid = 1; uid <= ages.length; uid++) {
      store.messages.saveBody(
        store.messages.byUid(inbox.id, uid)!.id,
        _raw('text of $uid'),
        searchableText: 'findable$uid',
        textOnly: true,
      );
    }
  });
  tearDown(() {
    store.close();
    directory.deleteSync(recursive: true);
  });

  bool hasText(int uid) =>
      store.messages.body(store.messages.byUid(inbox.id, uid)!.id) != null;

  OfflineMail offlineMail({
    Future<int> Function(DateTime receivedBefore, DateTime keepOpenedSince)?
    prune,
  }) {
    final offline = OfflineMail(
      store,
      android: false,
      now: () => now,
      power: () async => const PowerState(charging: true, unmetered: true),
      prefetch: ({since, max}) async => PrefetchResult.none,
      free: (_) async => 0,
      prune: prune,
    );
    addTearDown(offline.dispose);
    return offline;
  }

  test('a shorter range removes the older text and keeps the rest, the '
      'drafts and the outbox; the space shown is read again', () async {
    final draft = store.drafts.save(
      accountId: account.id,
      content: '{"subject":"Local draft"}',
      attachments: const [],
    );
    final waiting = store.outbox.enqueue(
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

    final offline = offlineMail();
    OfflineRange.setting.write(store.settings, OfflineRange.all);
    expect(await offline.space(), (count: 5, bytes: 45));
    var notified = 0;
    offline.addListener(() => notified++);

    offline.range = OfflineRange.quarter;
    // The pass the shorter range started.
    expect(await offline.pruneOutsideRange(), 2);
    expect(
      [for (var uid = 1; uid <= 5; uid++) hasText(uid)],
      [false, false, true, true, true],
    );
    expect((await offline.space()).count, 3);
    expect(notified, greaterThanOrEqualTo(2));

    offline.range = OfflineRange.month;
    await offline.pruneOutsideRange();
    expect(
      [for (var uid = 1; uid <= 5; uid++) hasText(uid)],
      [false, false, false, true, true],
    );
    // The emails stay in the list, with their previews.
    expect(store.messages.byUid(inbox.id, 1)?.subject, 'Message 1');
    expect(store.messages.search('findable1'), isEmpty);
    expect(store.messages.search('findable4'), hasLength(1));
    expect(store.drafts.byId(draft), isNotNull);
    expect(store.outbox.byId(waiting.id), isNotNull);
    expect(store.outbox.byId(failed.id)?.state, OutboxState.failed);
  });

  test('a wider range, Off, or the same range removes nothing', () async {
    final asked = <DateTime>[];
    final offline = offlineMail(
      prune: (before, keep) async {
        asked.add(before);
        return 0;
      },
    );
    OfflineRange.setting.write(store.settings, OfflineRange.month);
    offline.range = OfflineRange.year;
    offline.range = OfflineRange.all;
    offline.range = OfflineRange.all;
    offline.range = OfflineRange.off;
    offline.range = OfflineRange.month;
    await Future<void>.delayed(Duration.zero);
    expect(asked, isEmpty);
    expect([
      for (var uid = 1; uid <= 5; uid++) hasText(uid),
    ], everyElement(true));
  });

  test('runs in the worker once, with the new range and the opened '
      'emails kept; changes while it runs add one more pass', () async {
    final asked = <({DateTime before, DateTime keep})>[];
    final gate = Completer<void>();
    final offline = offlineMail(
      prune: (before, keep) async {
        asked.add((before: before, keep: keep));
        if (asked.length == 1) await gate.future;
        return 2;
      },
    );
    OfflineRange.setting.write(store.settings, OfflineRange.all);
    offline.range = OfflineRange.year;
    offline.range = OfflineRange.quarter;
    offline.range = OfflineRange.month;
    final total = offline.pruneOutsideRange();
    gate.complete();
    expect(await total, 4);
    expect(asked, [
      (
        before: now.subtract(const Duration(days: 366)),
        keep: now.subtract(OfflineMail.keepOpened),
      ),
      (
        before: now.subtract(const Duration(days: 30)),
        keep: now.subtract(OfflineMail.keepOpened),
      ),
    ]);
    // Nothing was removed here: the worker does it.
    expect(hasText(1), isTrue);
  });
}
