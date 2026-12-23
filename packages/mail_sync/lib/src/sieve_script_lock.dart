// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:collection';

import 'package:mail_store/mail_store.dart';

/// One change at a time to an account's Sieve scripts. The rules
/// ([ServerRules]) and the out-of-office reply ([VacationResponder]) both
/// read, change and store the same script: overlapping, the later one
/// would undo the other's change. When both wait, the user's goes first.
///
/// Works within one isolate, for the writers given the same lock (see
/// [SyncEngine.vacation]).
final class SieveScriptLock {
  final _busy = <AccountId, _Waiting>{};

  /// Runs [action] once no other change to the account's scripts is under
  /// way; [user] for a change the user waits on.
  Future<T> run<T>(
    AccountId accountId,
    Future<T> Function() action, {
    required bool user,
  }) async {
    final waiting = _busy[accountId];
    if (waiting == null) {
      _busy[accountId] = _Waiting();
    } else {
      final turn = Completer<void>();
      (user ? waiting.user : waiting.background).add(turn);
      await turn.future;
    }
    try {
      return await action();
    } finally {
      final waiting = _busy[accountId]!;
      final next = waiting.user.isNotEmpty
          ? waiting.user.removeFirst()
          : waiting.background.isNotEmpty
          ? waiting.background.removeFirst()
          : null;
      if (next == null) {
        _busy.remove(accountId);
      } else {
        next.complete();
      }
    }
  }
}

final class _Waiting {
  final user = Queue<Completer<void>>();
  final background = Queue<Completer<void>>();
}
