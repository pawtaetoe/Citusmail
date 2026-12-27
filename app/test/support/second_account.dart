// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';

/// Adds bob@citusmail.test, whose server has an inbox and only the
/// [folders] named (as 'Archive', 'Trash'), with an unread message for each
/// of [subjects]. Gives those messages, in order.
List<StoredMessage> addSecondAccount(
  MailStore store, {
  String email = 'bob@citusmail.test',
  Set<String> folders = const {},
  required List<String> subjects,
}) {
  final account = store.accounts.add(
    NewAccount(
      email: email,
      username: email,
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
    ImapMailboxInfo(encodedName: 'INBOX', delimiter: '/', attributes: const {}),
    for (final name in folders)
      ImapMailboxInfo(
        encodedName: name,
        delimiter: '/',
        attributes: {'\\$name'},
      ),
  ]);
  for (final box in boxes) {
    store.mailboxes.saveSyncState(
      box.id,
      const MailboxSyncState(uidValidity: 1, uidNext: 100),
    );
  }
  final inbox = store.mailboxes.inbox(account.id)!;
  store.messages.upsertSummaries(inbox.id, [
    for (final (i, subject) in subjects.indexed)
      MessageSummary(
        uid: 1 + i,
        receivedAt: DateTime.utc(2026, 10, 20, 8, i),
        subject: subject,
        from: const MailAddress(
          displayName: 'Erin',
          localPart: 'erin',
          domain: 'x.example',
        ),
      ),
  ]);
  return [
    for (final (i, _) in subjects.indexed)
      store.messages.byUid(inbox.id, 1 + i)!,
  ];
}
