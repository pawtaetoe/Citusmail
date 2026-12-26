// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// What the reader and the Privacy report know besides a message: the
// server to believe and the user's own domains.

import 'dart:convert';
import 'dart:typed_data';

import 'package:citusmail/src/features/compose/state/compose_starter.dart';
import 'package:citusmail/src/features/inbox/state/mail_counts.dart';
import 'package:citusmail/src/features/inbox/state/mail_location.dart';
import 'package:citusmail/src/features/inbox/state/message_list_model.dart';
import 'package:citusmail/src/features/organise/state/privacy_report_model.dart';
import 'package:citusmail/src/features/reader/state/reader_controller.dart';
import 'package:citusmail/src/features/reader/state/reader_state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_sync/mail_sync.dart';
import 'package:mail_trust/mail_trust.dart';

import 'support/test_app.dart';

void main() {
  late TestApp app;
  setUp(() async => app = await TestApp.create());
  tearDown(() => app.dispose());

  StoredMessage seed(int uid, String from, String body) {
    final store = app.store;
    final inbox = store.mailboxes.inbox(store.accounts.all().single.id)!;
    final [local, domain] = from.split('@');
    final results = 'mail.citusmail.test; dmarc=pass header.from=$domain';
    store.messages.upsertSummaries(inbox.id, [
      MessageSummary(
        uid: uid,
        receivedAt: DateTime.now().toUtc().subtract(const Duration(hours: 1)),
        subject: 'Message $uid',
        from: MailAddress(localPart: local, domain: domain),
        size: 2000,
        flags: MessageFlags.fromImap([r'\Seen']),
        headers: {
          'authentication-results': [results],
        },
      ),
    ]);
    final message = store.messages.byUid(inbox.id, uid)!;
    final raw =
        'Authentication-Results: $results\r\n'
        'From: $from\r\n'
        'Subject: Message $uid\r\n'
        'Content-Type: text/html; charset=utf-8\r\n'
        '\r\n'
        '$body\r\n';
    store.messages.saveBody(
      message.id,
      Uint8List.fromList(utf8.encode(raw)),
      searchableText: '',
    );
    return message;
  }

  test('the learned server and own domains decide the checks', () async {
    for (var i = 0; i < 20; i++) {
      seed(5000 + i, 'bo@friends.example', '<p>Hi</p>');
    }
    final shop = seed(
      5100,
      'news@shop.example',
      '<img src="https://cdn.shop.example/a.png" width="600">',
    );
    final lookalike = seed(5101, 'it@citusmai1.test', '<p>Hi</p>');
    app.store.imageSenders.allow('news@shop.example');

    final list = MessageListModel(app.store)..show(const InboxLocation());
    final counts = CountsController(
      app.store,
      list,
      FollowUpReminders(app.store),
    );
    final compose = ComposeStarter(
      app.services,
      accountInView: () => null,
      notify: (message, {undo}) {},
    );
    final reader = ReaderController(
      app.services,
      list,
      counts,
      compose,
      refresh: () {},
    );
    await reader.open(shop);
    expect((reader.reader.value as ReaderReady).trust.verified, isTrue);
    await reader.open(lookalike);
    expect(
      (reader.reader.value as ReaderReady).trust.level,
      isNot(TrustLevel.ok),
    );
    reader.dispose();
    compose.dispose();
    counts.dispose();
    list.dispose();

    final model = PrivacyReportModel(app.services);
    await model.load();
    expect(model.report.remoteImages, 0, reason: 'verified and allowed');
    expect(model.report.warned, 1);
    model.dispose();
  });
}
