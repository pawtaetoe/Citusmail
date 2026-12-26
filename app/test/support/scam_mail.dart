// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:convert';
import 'dart:typed_data';

import 'package:mail_store/mail_store.dart';

/// Gives every stored email a lookalike sender, so its check calls it a
/// scam. What was already found in the emails stays.
void makeScams(MailStore store) {
  final inbox = store.mailboxes.inbox(store.accounts.all().single.id)!;
  for (var uid = 1; uid < 2000; uid++) {
    final message = store.messages.byUid(inbox.id, uid);
    if (message == null) continue;
    final raw = store.messages.body(message.id);
    if (raw == null) continue;
    store.messages.saveBody(
      message.id,
      Uint8List.fromList([
        ...utf8.encode('From: PayPal <service@paypal-security.example>\r\n'),
        ...raw,
      ]),
      searchableText: message.subject ?? '',
    );
  }
}
