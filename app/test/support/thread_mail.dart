// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:convert';

import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';

/// Adds to the inbox of [accountId] a conversation of four emails
/// ("Site visit", then replies "Site visit 2" to "4", each repeating the
/// one before) and an email posing as PayPal ("Your account is limited").
void addThreadMail(MailStore store, AccountId accountId) {
  final inbox = store.mailboxes.inbox(accountId)!;
  void add(
    int uid,
    String subject,
    String body, {
    List<String> references = const [],
    MailAddress from = const MailAddress(
      displayName: 'Maya Lindqvist',
      localPart: 'maya',
      domain: 'example.com',
    ),
  }) {
    final sentAt = DateTime.utc(2026, 11, 3 + uid - 50, 9);
    store.messages.upsertSummaries(inbox.id, [
      MessageSummary(
        uid: uid,
        receivedAt: sentAt,
        sentAt: sentAt,
        subject: subject,
        messageId: 'visit-$uid@example.com',
        inReplyTo: references.lastOrNull,
        references: references,
        from: from,
      ),
    ]);
    final headers = [
      'From: ${from.displayName} <${from.address}>',
      'To: info@greenfield.example.com',
      'Subject: $subject',
      'Message-ID: <visit-$uid@example.com>',
      if (references.isNotEmpty) ...[
        'In-Reply-To: <${references.last}>',
        'References: ${references.map((r) => '<$r>').join(' ')}',
      ],
      'Content-Type: text/plain; charset=utf-8',
    ];
    store.messages.saveBody(
      store.messages.byUid(inbox.id, uid)!.id,
      utf8.encode('${headers.join('\r\n')}\r\n\r\n$body\r\n'),
      searchableText: body,
    );
  }

  add(50, 'Site visit', 'Can we visit the greenhouse on Friday?');
  for (var n = 2; n <= 4; n++) {
    add(
      48 + n + 1,
      'Site visit $n',
      'Answer $n: Friday at ten suits us.\r\n\r\n'
          'On 3 November 2026, Maya Lindqvist wrote:\r\n'
          '> Can we visit the greenhouse on Friday?',
      references: [for (var r = 50; r < 49 + n; r++) 'visit-$r@example.com'],
    );
  }
  add(
    54,
    'Your account is limited',
    'Please confirm your details today.',
    from: const MailAddress(
      displayName: 'PayPal',
      localPart: 'service',
      domain: 'paypal-security.example.com',
    ),
  );
}
