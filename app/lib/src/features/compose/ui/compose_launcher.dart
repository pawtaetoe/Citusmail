// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mail_compose/mail_compose.dart';
import 'package:mail_store/mail_store.dart' show Account;
import 'package:mail_sync/mail_sync.dart';

import '../../../core/widgets/motion/motion.dart';
import '../../../services/app_services.dart';
import '../../organise/ui/follow_up_sheet.dart';
import '../state/compose_controller.dart';
import '../state/outbox_controller.dart';
import '../state/send_later_times.dart';
import 'compose_page.dart';
import 'send_later_sheet.dart';

/// Opens the compose window (a large dialog on desktops, a full screen on
/// phones) and handles how it ended: undo for sends, a note for drafts.
abstract final class ComposeLauncher {
  static Future<void> open(
    BuildContext context,
    AppServices services,
    Draft draft, {
    Future<void> Function(Account account)? onSignIn,
    required bool Function() isOffline,
    required void Function(PendingSend pending, {bool offline}) onSent,
  }) async {
    final controller = ComposeController(services, draft);
    // A screen of its own, on phones and desktops alike: room to write,
    // and the inbox is one Close (or Back) away.
    final result = await Navigator.of(context).push<ComposeResult>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => ComposePage(controller: controller, onSignIn: onSignIn),
      ),
    );
    controller.dispose();
    if (!context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    switch (result) {
      case ComposeSent(:final pending, :final followUp):
        // A scheduled message only needs a connection at its time.
        final offline = pending.scheduledFor == null && isOffline();
        onSent(pending, offline: offline);
        _offerUndo(
          context,
          services,
          pending,
          followUp,
          offline: offline,
          reopen: (draft) => open(
            context,
            services,
            draft,
            onSignIn: onSignIn,
            isOffline: isOffline,
            onSent: onSent,
          ),
        );
      case ComposeClosed(outcome: DraftOutcome.savedToServer):
        messenger.showNotice('Saved to Drafts.');
      case ComposeClosed(outcome: DraftOutcome.keptOnDevice):
        messenger.showNotice(
          'This account has no Drafts folder; the draft is kept on this device.',
        );
      case ComposeClosed(
            outcome: DraftOutcome.discarded || DraftOutcome.unchanged,
          ) ||
          null:
        break;
    }
  }

  /// "Sending…" ("Waiting for a connection" while [offline]) with Undo
  /// until the message actually leaves.
  static void _offerUndo(
    BuildContext context,
    AppServices services,
    PendingSend pending,
    FollowUp? followUp, {
    required bool offline,
    required Future<void> Function(Draft draft) reopen,
  }) {
    final messenger = ScaffoldMessenger.of(context);
    final scheduled = pending.scheduledFor;
    // A scheduled message was queued on the send-later clock.
    final left = pending.undoUntil.difference(
      scheduled == null ? DateTime.now() : SendLaterTimes.clock(),
    );
    messenger.showUndo(
      content: Text(
        [
          scheduled == null
              ? offline
                    ? '${OutboxController.waitingForConnection}…'
                    : 'Sending…'
              : '${SendLaterSheet.sendsAt(context, scheduled)}. '
                    'It waits in your Outbox.',
          if (followUp != null)
            '${FollowUpSheet.remindsAt(context, followUp.due)}.',
        ].join(' '),
      ),
      duration: left.isNegative ? Duration.zero : left,
      onUndo: () {
        final restored = ComposeController.undoSend(
          services,
          pending,
          followUp,
        );
        if (restored == null) {
          messenger.showNotice('Too late: the message is on its way.');
        } else if (context.mounted) {
          unawaited(reopen(restored));
        }
      },
    );
  }
}
