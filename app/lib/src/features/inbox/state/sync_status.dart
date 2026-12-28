// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_sync/mail_sync.dart';

/// How the accounts' sync is going, in one line for the list header.
sealed class SyncStatus {
  const SyncStatus();
}

final class SyncIdle extends SyncStatus {
  const SyncIdle(this.lastSynced);

  final DateTime? lastSynced;
}

final class SyncRunning extends SyncStatus {
  const SyncRunning();
}

final class SyncProblem extends SyncStatus {
  const SyncProblem(
    this.kind,
    this.account, {
    this.accountId,
    this.oauth = false,
    this.others = 0,
  });

  final SyncFailureKind kind;
  final String account;
  final AccountId? accountId;

  /// The account signs in with OAuth: a refused login means its sign-in
  /// ended, not a wrong password.
  final bool oauth;

  /// How many more accounts fail, those only offline left out.
  final int others;
}

/// Follows the sync worker's events: the last event of each account, and
/// the [status] line made from them.
final class SyncStatusController {
  SyncStatusController(this._store, this._worker, {this.onEvent}) {
    _events = _worker.events.listen(_record);
  }

  final MailStore _store;
  final SyncWorker _worker;

  /// Runs after each sync event, once [status] is up to date.
  void Function(SyncEvent event)? onEvent;

  /// Asks for an account's new password or sign-in (set by the screen
  /// that can show it).
  void Function(Account account)? onReconnect;

  final status = ValueNotifier<SyncStatus>(const SyncIdle(null));

  late final StreamSubscription<SyncEvent> _events;
  final Map<AccountId, SyncEvent> _lastEvent = {};

  SyncEvent? lastEvent(AccountId accountId) => _lastEvent[accountId];

  Future<void> syncNow() async {
    try {
      await _worker.syncNow();
    } on SyncWorkerException {
      // Shown through the account's failure event.
    }
  }

  /// Fixes the login of the account in [problem], if that is the problem.
  void reconnect(SyncProblem problem) {
    final account = problem.accountId == null
        ? null
        : _store.accounts.byId(problem.accountId!);
    if (account != null) onReconnect?.call(account);
  }

  /// As if the sync worker sent [event] (tests).
  @visibleForTesting
  void debugEvent(SyncEvent event) => _record(event);

  /// The account was removed: it no longer counts in [status].
  void forget(AccountId accountId) {
    if (_lastEvent.remove(accountId) != null) _refresh();
  }

  void _record(SyncEvent event) {
    // The worker's last word on an account just removed.
    if (_store.accounts.byId(event.accountId) == null) return;
    _lastEvent[event.accountId] = event;
    _refresh();
    onEvent?.call(event);
  }

  void _refresh() {
    final next = _computeStatus();
    // "Updated 10:42" again within the same minute: the line is the same,
    // so the screen isn't told (it would build again for nothing).
    if (!_sameLine(status.value, next)) status.value = next;
  }

  static bool _sameLine(SyncStatus a, SyncStatus b) => switch ((a, b)) {
    (SyncIdle(lastSynced: final x?), SyncIdle(lastSynced: final y?)) =>
      x.difference(y).inMinutes == 0 && x.minute == y.minute,
    _ => false,
  };

  SyncStatus _computeStatus() {
    if (_lastEvent.values.any((e) => e is AccountSyncStarted)) {
      return const SyncRunning();
    }
    for (final MapEntry(key: accountId, value: event) in _lastEvent.entries) {
      if (event is AccountSyncFailed) {
        final account = _store.accounts.byId(accountId);
        return SyncProblem(
          event.failure.kind,
          account?.email ?? '',
          accountId: accountId,
          oauth: account?.usesOAuth ?? false,
          others: _lastEvent.values
              .whereType<AccountSyncFailed>()
              .where(
                (e) =>
                    e.accountId != accountId &&
                    e.failure.kind != SyncFailureKind.network,
              )
              .length,
        );
      }
    }
    return SyncIdle(DateTime.now());
  }

  /// Stops following the events.
  void dispose() {
    unawaited(_events.cancel());
    status.dispose();
  }
}
