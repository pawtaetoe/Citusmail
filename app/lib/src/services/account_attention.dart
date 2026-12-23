// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_sync/mail_sync.dart';

/// Accounts whose server refused the password or sign-in, so the sync
/// engine stopped logging in for them in the background.
///
/// An account is in [accounts] from its last sync that failed for
/// authentication until a sync works or it gets a new password
/// ([clear]). Other failures (offline, server busy) leave it as it is.
final class AccountAttention {
  AccountAttention(Stream<SyncEvent> events) {
    _events = events.listen(_record);
  }

  late final StreamSubscription<SyncEvent> _events;
  final _accounts = ValueNotifier<Set<AccountId>>(const {});

  /// The accounts that need a new password or sign-in.
  ValueListenable<Set<AccountId>> get accounts => _accounts;

  bool needs(AccountId accountId) => _accounts.value.contains(accountId);

  /// The account has a new password, or is gone.
  void clear(AccountId accountId) {
    if (!needs(accountId)) return;
    _accounts.value = {..._accounts.value}..remove(accountId);
  }

  /// As if the sync worker sent [event] (tests).
  @visibleForTesting
  void debugEvent(SyncEvent event) => _record(event);

  void _record(SyncEvent event) {
    switch (event) {
      case AccountSyncFailed(
            failure: SyncFailure(kind: SyncFailureKind.authentication),
          )
          when !needs(event.accountId):
        _accounts.value = {..._accounts.value, event.accountId};
      case AccountSynced():
        clear(event.accountId);
      case _:
        break;
    }
  }

  /// Stops following the sync events.
  Future<void> dispose() async {
    await _events.cancel();
    _accounts.dispose();
  }
}
