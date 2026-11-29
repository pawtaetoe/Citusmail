// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/foundation.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_sync/mail_sync.dart';

import '../../organise/state/queued_unsubscribes.dart';

/// Whether the app is offline, and how many changes wait to sync.
@immutable
final class OfflineState {
  const OfflineState({required this.offline, this.waiting = 0});

  static const online = OfflineState(offline: false);

  /// No account can reach its server now.
  final bool offline;

  /// Changes made on this device that go to the servers once online
  /// (moves, deletions, flags, sends, one-click unsubscriptions).
  final int waiting;

  /// "Offline · 3 changes will sync", or "Offline".
  String get line => switch (waiting) {
    0 => 'Offline',
    1 => 'Offline · 1 change will sync',
    _ => 'Offline · $waiting changes will sync',
  };

  @override
  bool operator ==(Object other) =>
      other is OfflineState &&
      other.offline == offline &&
      other.waiting == waiting;

  @override
  int get hashCode => Object.hash(offline, waiting);
}

/// "Offline" for the mail screen: no account could connect at its last
/// try (each one's last sync ended failing for the network), with the
/// number of changes queued in the outbox. [record] each sync event and
/// [update] after each change the user makes; [onBackOnline] runs when an
/// account connects again after being offline (what waited for a
/// connection goes then).
final class OfflineStatus {
  OfflineStatus(this._store);

  final MailStore _store;

  /// Whether each account's last sync that ended could not connect.
  final _unreachable = <AccountId, bool>{};

  final state = ValueNotifier<OfflineState>(OfflineState.online);

  /// After being offline, an account connected again.
  VoidCallback? onBackOnline;

  bool get offline => state.value.offline;

  /// A sync event: how its account's last sync ended (one starting
  /// changes nothing yet).
  void record(SyncEvent event) {
    switch (event) {
      case AccountSynced():
        _unreachable[event.accountId] = false;
      case AccountSyncFailed(:final failure):
        _unreachable[event.accountId] = failure.kind == SyncFailureKind.network;
      case AccountSyncStarted():
        return;
    }
    _compute();
  }

  /// After a change the user made: while offline, the count of what
  /// waits is read again (online, nothing is read).
  void update() {
    if (state.value.offline) _compute();
  }

  void _compute() {
    // Online (the usual case), nothing is read from the store.
    final allDown =
        _unreachable.isNotEmpty && _unreachable.values.every((down) => down);
    final offline =
        allDown &&
        _store.accounts.all().every((a) => _unreachable[a.id] ?? false);
    final was = state.value.offline;
    state.value = OfflineState(
      offline: offline,
      waiting: offline
          ? _store.outbox.waitingCount() + QueuedUnsubscribes(_store).all.length
          : 0,
    );
    if (was && !offline) onBackOnline?.call();
  }

  void dispose() => state.dispose();
}
