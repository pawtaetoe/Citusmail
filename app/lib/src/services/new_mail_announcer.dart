// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:mail_sync/mail_sync.dart';

import 'app_services.dart';
import 'latest_code.dart';
import 'mail_notifier.dart';

/// While the app runs: after each sync, claims new mail and announces it,
/// unless the user is looking at the app (then the list shows it); posts
/// reminders of bills and trials when it is time; and announces snoozed
/// mail that came back ([backFromSnooze]). Takes down notifications of
/// mail since read, moved or deleted, here or elsewhere, as each sync
/// starts (every change here asks for one) and ends. Also keeps the "Latest code"
/// tile's value up to date ([LatestCode]): a new code, or one deleted
/// here (a sync follows every change).
final class NewMailAnnouncer {
  NewMailAnnouncer(this._services, this._notifier, {LatestCode? latestCode})
    : _tracker = NewMailTracker(_services.store),
      _latestCode = latestCode ?? LatestCode(_services.store) {
    _events = _services.worker.events.listen(_onEvent);
  }

  final AppServices _services;
  final MailNotifier? _notifier;
  final NewMailTracker _tracker;
  final LatestCode _latestCode;
  late final StreamSubscription<SyncEvent> _events;

  void _onEvent(SyncEvent event) {
    // Also when offline: a code deleted here is let go of at once.
    if (event is AccountSynced || event is AccountSyncFailed) {
      unawaited(_latestCode.update());
    }
    if (_notifier case final notifier?) {
      unawaited(notifier.withdrawHandled(_services.store, event.accountId));
    }
    if (event is! AccountSynced) return;
    // Always claimed, so mail seen here is not announced later by the
    // background job.
    final mail = _tracker.claim(event.accountId);
    final notifier = _notifier;
    if (notifier == null) return;
    unawaited(notifier.remind(_services.store));
    // Follow-ups held back overnight go out in the morning.
    followUpsBack();
    // A message that could not be sent: a quiet note while the app is
    // away. In front, the mail screen tells the user itself.
    if (_services.settings.notifications && !inFront) {
      unawaited(notifier.announceFailedSends(_services.store));
    }
    if (mail.isEmpty) return;
    if (!_services.settings.notifications) return;
    if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
      return;
    }
    final account = _services.store.accounts.byId(event.accountId);
    if (account != null) {
      unawaited(
        notifier.announce(
          _services.store,
          account,
          mail,
          loadText: _services.worker.loadText,
        ),
      );
    }
  }

  /// Whether the user has the app in front: the mail screen then tells
  /// them what failed to send, not a notification. Unknown counts as in
  /// front (as before the first lifecycle change).
  static bool get inFront => switch (WidgetsBinding.instance.lifecycleState) {
    null || AppLifecycleState.resumed || AppLifecycleState.inactive => true,
    _ => false,
  };

  /// Announces snoozed mail that came back, by the same rules as new
  /// mail: not while the user is looking at the app (the list shows it on
  /// top), nor with notifications off.
  void backFromSnooze(BackFromSnooze back) {
    final notifier = _notifier;
    if (notifier == null || back.isEmpty) return;
    if (!_services.settings.notifications) return;
    if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
      return;
    }
    unawaited(
      notifier.announceBackFromSnooze(
        _services.store,
        back,
        loadText: _services.worker.loadText,
      ),
    );
  }

  /// Announces sent mail back with "No reply yet" (see
  /// [MailNotifier.announceFollowUps]): not while the user is looking at
  /// the app (the inbox shows it on top).
  void followUpsBack() {
    final notifier = _notifier;
    if (notifier == null) return;
    unawaited(
      notifier.announceFollowUps(
        _services.store,
        inFront:
            WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed,
      ),
    );
  }

  Future<void> dispose() => _events.cancel();
}
