// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Drafts written elsewhere: opening and closing one never harms the copy
// on the server.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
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

  StoredMessage draft(String type, String body, {bool textOnly = false}) {
    final box = c.box('Drafts');
    app.store.messages.upsertSummaries(box.id, [
      MessageSummary(
        uid: 9,
        receivedAt: DateTime.utc(2026, 11),
        subject: 'Lease',
        messageId: 'lease@x.example',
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
          'Message-ID: <lease@x.example>',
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
}
