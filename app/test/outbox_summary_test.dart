// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:convert';

import 'package:citusmail/src/features/inbox/state/outbox_summary.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_store/mail_store.dart';

OutboxEntry _entry(String? raw) => OutboxEntry(
  id: 1,
  accountId: const AccountId(1),
  action: SendAction(from: 'me@example.com', recipients: ['a@example.com']),
  state: OutboxState.pending,
  attempts: 0,
  createdAt: DateTime(2026),
  notBefore: DateTime(2026),
  data: raw == null ? null : utf8.encode(raw),
);

void main() {
  test('reads subject and recipients from the queued message', () {
    final summary = OutboxSummary.of(
      _entry(
        'From: me@example.com\r\nTo: a@example.com, b@example.com\r\n'
        'Subject: Hello\r\n\r\nbody',
      ),
    );
    expect(summary.subject, 'Hello');
    expect(summary.hasSubject, isTrue);
    expect(summary.to, ['a@example.com', 'b@example.com']);
  });

  test('no data gives an empty summary', () {
    final summary = OutboxSummary.of(_entry(null));
    expect(summary.hasSubject, isFalse);
    expect(summary.to, isEmpty);
  });

  test('blank subject counts as none', () {
    expect(
      OutboxSummary.of(_entry('Subject:  \r\n\r\nbody')).hasSubject,
      isFalse,
    );
  });
}
