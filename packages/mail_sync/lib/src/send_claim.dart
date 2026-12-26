// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:mail_store/mail_store.dart';

/// A send only this engine may hand to the SMTP server, until [accepted]
/// or [release]. Stored, so it holds against other isolates and processes
/// too; short, but renewed until [stop], so after a crash the send is
/// tried again soon.
final class SendClaim {
  SendClaim._(this._outbox, this.entry, this._until, this._ahead, this._lease) {
    _renewal = Timer.periodic(_lease ~/ 4, (_) => _renewInTime());
  }

  /// Claims [entry] for [lease], or null if it is not to be sent now.
  /// [now] is the time the replay goes by, if not the clock's.
  static SendClaim? take(
    OutboxRepository outbox,
    OutboxEntry entry, {
    required Duration lease,
    DateTime? now,
  }) {
    final clock = DateTime.now();
    final at = now ?? clock;
    final until = at.add(lease);
    final claimed = outbox.claimSend(entry.id, now: at, until: until);
    if (claimed == null) return null;
    return SendClaim._(outbox, claimed, until, at.difference(clock), lease);
  }

  final OutboxRepository _outbox;

  /// The entry as it was before the claim.
  final OutboxEntry entry;
  DateTime _until;

  /// How far the replay's time is ahead of the clock.
  final Duration _ahead;
  final Duration _lease;
  late final Timer _renewal;
  bool _held = true;

  /// Called when the claim ran out and another engine took the send.
  void Function()? onLost;

  /// Extends the claim; false if it was lost.
  bool renew() {
    final until = DateTime.now().add(_ahead + _lease);
    if (!_outbox.renewClaim(entry.id, held: _until, until: until)) return false;
    _until = until;
    return true;
  }

  void _renewInTime() {
    try {
      if (renew()) return;
    } on Object {
      return; // The store is busy: the next turn is still in time.
    }
    stop();
    onLost?.call();
  }

  /// Records that the SMTP server has the message; returns the action as
  /// it is now.
  SendAction accepted() {
    stop();
    _held = false;
    return _outbox.acceptClaimed(entry);
  }

  /// Puts the entry back as it was, unless it was [accepted]. False if the
  /// claim was lost.
  bool release() => !_held || _outbox.releaseClaim(entry, held: _until);

  /// Stops renewing.
  void stop() => _renewal.cancel();
}
