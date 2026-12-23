// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Drafts written elsewhere: opening and closing one never harms the copy
// on the server.

import 'dart:convert';

import 'package:citusmail/src/features/compose/state/compose_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_compose/mail_compose.dart';
import 'package:mail_store/mail_store.dart';

import 'support/controllers.dart';
import 'support/test_app.dart';

void main() {
  late TestApp app;
  late Controllers c;
  setUp(() async {
    app = await TestApp.create();
    c = Controllers(app);
  });
  tearDown(() {
    c.dispose();
    return app.dispose();
  });

  StoredMessage draft(
    String type,
    String body, {
    bool textOnly = false,
    String? messageId = 'lease@x.example',
  }) {
    final box = c.box('Drafts');
    app.store.messages.upsertSummaries(box.id, [
      MessageSummary(
        uid: 9,
        receivedAt: DateTime.utc(2026, 11),
        subject: 'Lease',
        messageId: messageId,
        flags: MessageFlags.fromImap([r'\Draft', r'\Seen']),
      ),
    ]);
    final message = app.store.messages.byUid(box.id, 9)!;
    app.store.messages.saveBody(
      message.id,
      utf8.encode(
        [
          'From: alice@citusmail.test',
          'To: carol@x.example',
          'Subject: Lease',
          if (messageId != null) 'Message-ID: <$messageId>',
          'Content-Type: $type',
          '',
          body,
        ].join('\r\n'),
      ),
      searchableText: '',
      textOnly: textOnly,
    );
    return message;
  }

  test(
    'a draft with only its text here never opens without its files',
    () async {
      await c.compose.editDraft(
        draft('text/plain', 'See the attached lease.', textOnly: true),
      );
      expect(c.drafts, isEmpty);
      expect(c.lastNotice, 'Can\'t open the draft while offline.');
    },
  );

  test('a draft without a Message-ID, closed as it was opened, is not saved '
      'again', () async {
    await c.compose.editDraft(
      draft('text/plain', 'Some text', messageId: null),
    );
    final compose = ComposeController(app.services, c.drafts.single);
    addTearDown(compose.dispose);
    final result = compose.close() as ComposeClosed;
    expect(result.outcome, DraftOutcome.unchanged);
    expect(app.store.outbox.all(c.accountId), isEmpty);
  });

  test('a draft without a Message-ID, closed after a change, replaces '
      'exactly that copy', () async {
    final message = draft('text/plain', 'Some text', messageId: null);
    await c.compose.editDraft(message);
    final compose = ComposeController(app.services, c.drafts.single);
    addTearDown(compose.dispose);
    compose.setSubject('Lease, signed');
    final result = compose.close() as ComposeClosed;
    expect(result.outcome, DraftOutcome.savedToServer);
    final action = app.store.outbox.all(c.accountId).single.action;
    final replaced = (action as AppendAction).replaces!;
    expect(replaced.mailboxId, message.mailboxId);
    expect(replaced.uid, message.uid);
  });

  group('a formatted draft', () {
    late ComposeController compose;
    setUp(() async {
      await c.compose.editDraft(
        draft('text/html', '<h1>Offer</h1><p>Some <b>bold</b> text</p>'),
      );
      compose = ComposeController(app.services, c.drafts.single);
    });
    tearDown(() => compose.dispose());

    test('closed as it was opened stays as it is on the server', () {
      final result = compose.close() as ComposeClosed;
      expect(result.outcome, DraftOutcome.unchanged);
      expect(app.store.outbox.all(c.accountId), isEmpty);
      expect(app.store.drafts.all(), isEmpty);
      expect(app.store.messages.byUid(c.box('Drafts').id, 9), isNotNull);
    });

    test('closed after a change is replaced on the server', () {
      compose.setSubject('Lease, signed');
      final result = compose.close() as ComposeClosed;
      expect(result.outcome, DraftOutcome.savedToServer);
      expect(app.store.outbox.all(c.accountId).map((e) => e.action), [
        isA<AppendAction>(),
        isA<RemoveDraftAction>(),
      ]);
    });
  });
}
