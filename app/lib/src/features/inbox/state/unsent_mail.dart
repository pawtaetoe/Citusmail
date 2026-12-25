// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:mail_store/mail_store.dart';

/// Mail of one account that is only on this device, and is lost when the
/// account is removed.
final class UnsentMail {
  const UnsentMail({
    this.waiting = 0,
    this.failed = 0,
    this.scheduled = 0,
    this.drafts = 0,
  });

  factory UnsentMail.of(MailStore store, AccountId accountId) {
    var waiting = 0, failed = 0, scheduled = 0;
    var drafts = store.drafts.forAccount(accountId).length;
    for (final entry in store.outbox.all(accountId)) {
      switch (entry.action) {
        // It was sent: only its copy in Sent is missing.
        case SendAction(smtpAccepted: true):
          break;
        case SendAction() when entry.state == OutboxState.failed:
          failed++;
        case SendAction(schedule: _?):
          scheduled++;
        case SendAction():
          waiting++;
        // Closed, and not on the server yet.
        case AppendAction(:final flags) when flags.contains(r'\Draft'):
          drafts++;
        default:
          break;
      }
    }
    return UnsentMail(
      waiting: waiting,
      failed: failed,
      scheduled: scheduled,
      drafts: drafts,
    );
  }

  /// Emails on their way out, or in their undo delay.
  final int waiting;

  /// Emails that couldn't be sent.
  final int failed;

  /// Emails with a time to go out ("Send later").
  final int scheduled;

  /// Drafts the server doesn't have.
  final int drafts;

  /// "2 emails waiting to be sent and 1 draft", or null when there is
  /// nothing to lose.
  String? get description {
    String count(int n, String one) => n == 1 ? '1 $one' : '$n ${one}s';
    final parts = [
      if (waiting > 0) '${count(waiting, 'email')} waiting to be sent',
      if (failed > 0) '${count(failed, 'email')} that couldn\'t be sent',
      if (scheduled > 0) count(scheduled, 'scheduled email'),
      if (drafts > 0) count(drafts, 'draft'),
    ];
    if (parts.length < 2) return parts.firstOrNull;
    return '${parts.take(parts.length - 1).join(', ')} and ${parts.last}';
  }
}
