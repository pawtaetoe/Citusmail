// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';

/// Made-up accounts that are easy to mix up: two with the same name before
/// the @, long addresses, one with a sender name, and large unread counts.
const manyAccounts = [
  (email: 'sam.fairweather@studio-example.com', name: null, unread: 1200),
  (email: 'sam.fairweather@example-housing.org', name: null, unread: 1050),
  (email: 'jo@example.net', name: null, unread: 0),
  (
    email: 'margaret.featherstonehaugh@mail.example-university.edu',
    name: null,
    unread: 12,
  ),
  (email: 'office@example.org', name: 'Sam Fairweather', unread: 3),
];

/// Adds [manyAccounts], each with an inbox holding its unread mail.
void seedManyAccounts(MailStore store) {
  for (final (:email, :name, :unread) in manyAccounts) {
    final account = store.accounts.add(
      NewAccount(
        email: email,
        username: email,
        displayName: name,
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
    final boxes = store.mailboxes.replaceAll(account.id, [
      ImapMailboxInfo(
        encodedName: 'INBOX',
        delimiter: '/',
        attributes: const {},
      ),
    ]);
    store.messages.upsertSummaries(boxes.single.id, [
      for (var i = 0; i < unread; i++)
        MessageSummary(
          uid: 1 + i,
          receivedAt: DateTime.utc(2026, 11).subtract(Duration(minutes: i)),
          subject: 'Newsletter ${i + 1}',
          from: const MailAddress(localPart: 'news', domain: 'shop.example'),
        ),
    ]);
  }
}
