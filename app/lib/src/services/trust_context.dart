// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:mail_store/mail_store.dart';
import 'package:mail_trust/mail_trust.dart';

/// What the message checks need besides a message of [accountId]: which
/// server's verification results to believe, learned from the account's
/// recent inbox mail, and the user's own domains.
TrustContext trustContext(MailStore store, AccountId accountId) {
  final inbox = store.mailboxes.inbox(accountId);
  final account = store.accounts.byId(accountId);
  return TrustContext(
    trustedAuthServId: inbox == null
        ? null
        : AuthServIds.learn(
            store.messages.firstHeaderValues(
              inbox.id,
              'authentication-results',
            ),
            serverHosts: {?account?.imap.host},
          ),
    ownDomains: {
      for (final account in store.accounts.all())
        ?Domains.registrable(
          account.email.substring(account.email.lastIndexOf('@') + 1),
        ),
    },
  );
}
