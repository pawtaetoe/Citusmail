// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:mail_store/mail_store.dart';

/// Short names that tell the user's accounts apart on a list row.
abstract final class AccountNames {
  /// The part of each address no other account shares: before the @
  /// ("work"), else after it ("riverside.example"), else all of it. Empty
  /// with fewer than two accounts, which need no telling apart.
  static Map<AccountId, String> short(List<Account> accounts) {
    if (accounts.length < 2) return const {};
    String local(Account a) => a.email.substring(0, a.email.lastIndexOf('@'));
    String domain(Account a) => a.email.substring(a.email.lastIndexOf('@') + 1);
    bool alone(Account a, String Function(Account) part) => !accounts.any(
      (b) => b.id != a.id && part(b).toLowerCase() == part(a).toLowerCase(),
    );
    return {
      for (final a in accounts)
        a.id: alone(a, local)
            ? local(a)
            : alone(a, domain)
            ? domain(a)
            : a.email,
    };
  }
}
