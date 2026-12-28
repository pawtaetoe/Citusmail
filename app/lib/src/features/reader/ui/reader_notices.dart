// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_sync/mail_sync.dart';

import '../../../app/app.dart' show appName;
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/ui/ui.dart';
import '../../inbox/state/mail_controller.dart';
import '../../organise/ui/follow_up_sheet.dart';
import '../../organise/ui/follow_ups_list.dart';
import '../../organise/ui/snooze_sheet.dart';
import '../../settings/ui/image_senders_page.dart';

/// What the app kept from the sender: trackers, hidden images (with the
/// choice to load them), and an ignored read-receipt request.
final class PrivacyNotice extends StatelessWidget {
  const PrivacyNotice({
    super.key,
    required this.controller,
    required this.reader,
  });

  final MailController controller;
  final ReaderReady reader;

  @override
  Widget build(BuildContext context) {
    final body = reader.view.body;
    final trackers = body.trackers == 1
        ? 'Blocked a tracker'
        : 'Blocked ${body.trackers} trackers';
    final images = body.remoteImages == 1
        ? '1 image is'
        : '${body.remoteImages} images are';
    final lines = <String>[
      if (body.trackers > 0)
        '$trackers that would tell ${_hosts(body.trackerHosts)} when you open this.',
      if (body.remoteImages > 0 && !reader.imagesShown)
        reader.imagesAllowed
            ? '$images hidden. Loading them shows the sender your IP address '
                  'and that you opened this.'
            : 'Images are hidden because this message may be a scam.',
      // Not on the user's own mail that asked for one (a receipt line).
      if (reader.view.message.headers.contains('disposition-notification-to') &&
          controller.receiptsFor(reader.message) == null)
        'The sender asked to be told when you read this. $appName didn\'t tell them.',
    ];
    if (lines.isEmpty) return const SizedBox.shrink();
    final colors = Theme.of(context).colorScheme;
    final canLoad =
        body.remoteImages > 0 && !reader.imagesShown && reader.imagesAllowed;
    // The app's promise at work, so it gets the brand's colour.
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: EdgeInsets.fromLTRB(14, 12, 14, canLoad ? 4 : 8),
      decoration: BoxDecoration(
        color: colors.primaryContainer.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(CitusTokens.radiusCard),
        border: Border.all(color: colors.primary.withValues(alpha: 0.18)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(AppIcons.privacy, size: 20, color: colors.primary),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final line in lines)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(
                      line,
                      style: TextStyle(color: colors.onPrimaryContainer),
                    ),
                  ),
                if (canLoad || (body.remoteImages > 0 && reader.imagesShown))
                  Wrap(
                    spacing: 4,
                    children: [
                      if (canLoad) ...[
                        CitusButton(
                          variant: CitusButtonVariant.link,
                          onPressed: () => controller.showImages(reader),
                          child: const Text('Load images'),
                        ),
                        if (reader.trust.verified)
                          CitusButton(
                            variant: CitusButtonVariant.link,
                            onPressed: () =>
                                controller.showImages(reader, always: true),
                            child: const Text('Always from this sender'),
                          ),
                      ],
                      // The senders whose images load, where images are.
                      CitusButton(
                        variant: CitusButtonVariant.link,
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) =>
                                ImageSendersPage(services: controller.services),
                          ),
                        ),
                        child: const Text('Image settings'),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static String _hosts(Set<String> hosts) {
    if (hosts.isEmpty) return 'the sender';
    final list = hosts.take(2).toList();
    return list.length < hosts.length
        ? '${list.join(', ')} and others'
        : list.join(' and ');
  }
}

/// Shown on mail from a sender the user blocked.
final class BlockedNotice extends StatelessWidget {
  const BlockedNotice({
    super.key,
    required this.controller,
    required this.block,
  });

  final MailController controller;
  final BlockedSender block;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
      decoration: BoxDecoration(
        color: colors.surfaceContainer,
        borderRadius: BorderRadius.circular(CitusTokens.radiusCard),
      ),
      child: Row(
        children: [
          Icon(AppIcons.block, size: 18, color: colors.onSurfaceVariant),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              block.kind == BlockKind.domain
                  ? 'You blocked everyone at ${block.value}.'
                  : 'You blocked ${block.value}.',
              style: TextStyle(color: colors.onSurfaceVariant),
            ),
          ),
          CitusButton(
            variant: CitusButtonVariant.link,
            onPressed: () => controller.unblock(block),
            child: const Text('Unblock'),
          ),
        ],
      ),
    );
  }
}

/// "Snoozed until …", with Unsnooze and Change time.
final class SnoozedNotice extends StatelessWidget {
  const SnoozedNotice({
    super.key,
    required this.controller,
    required this.message,
    required this.until,
  });

  final MailController controller;
  final StoredMessage message;
  final DateTime until;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
      decoration: BoxDecoration(
        color: colors.surfaceContainer,
        borderRadius: BorderRadius.circular(CitusTokens.radiusCard),
      ),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        alignment: WrapAlignment.spaceBetween,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(AppIcons.snooze, size: 18, color: colors.onSurfaceVariant),
                const SizedBox(width: 10),
                Text(
                  'Snoozed until ${SnoozeSheet.describe(context, until)}',
                  style: TextStyle(color: colors.onSurfaceVariant),
                ),
              ],
            ),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              CitusButton(
                variant: CitusButtonVariant.link,
                onPressed: () => controller.unsnooze([message]),
                child: const Text('Unsnooze'),
              ),
              CitusButton(
                variant: CitusButtonVariant.link,
                onPressed: () =>
                    SnoozeSheet.show(context, controller, [message]),
                child: const Text('Change time'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A sent message waiting for a reply ("Reminds you Thu 10:00 AM if no
/// reply", with Change and Cancel), or back with "No reply yet" (Done).
final class FollowUpNotice extends StatelessWidget {
  const FollowUpNotice({
    super.key,
    required this.controller,
    required this.message,
    required this.followUp,
  });

  final MailController controller;
  final StoredMessage message;
  final FollowUp followUp;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final returned = followUp.returned;
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
      decoration: BoxDecoration(
        color: colors.surfaceContainer,
        borderRadius: BorderRadius.circular(CitusTokens.radiusCard),
      ),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        alignment: WrapAlignment.spaceBetween,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (returned)
                  const NoReplyBadge()
                else ...[
                  Icon(
                    AppIcons.reminder,
                    size: 18,
                    color: colors.onSurfaceVariant,
                  ),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      FollowUpSheet.remindsAt(context, followUp.due),
                      style: TextStyle(color: colors.onSurfaceVariant),
                    ),
                  ),
                ],
              ],
            ),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: returned
                ? [
                    CitusButton(
                      variant: CitusButtonVariant.link,
                      onPressed: () =>
                          FollowUpSheet.show(context, controller, message),
                      child: const Text('Remind me again'),
                    ),
                    CitusButton(
                      variant: CitusButtonVariant.link,
                      onPressed: () => controller.endFollowUp(followUp),
                      child: const Text('Done'),
                    ),
                  ]
                : [
                    CitusButton(
                      variant: CitusButtonVariant.link,
                      onPressed: () =>
                          FollowUpSheet.show(context, controller, message),
                      child: const Text('Change'),
                    ),
                    CitusButton(
                      variant: CitusButtonVariant.link,
                      onPressed: () => controller.endFollowUp(followUp),
                      child: const Text('Cancel'),
                    ),
                  ],
          ),
        ],
      ),
    );
  }
}

final class ReaderNotice extends StatelessWidget {
  const ReaderNotice({
    super.key,
    required this.icon,
    required this.text,
    this.action,
  });

  final IconData icon;
  final String text;

  /// A button after the text, or under it where both don't fit.
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final words = Text(text, style: TextStyle(color: colors.onSurfaceVariant));
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: colors.surfaceContainer,
        borderRadius: BorderRadius.circular(CitusTokens.radiusCard),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18, color: colors.onSurfaceVariant),
          const SizedBox(width: 10),
          Expanded(
            child: switch (action) {
              null => words,
              final action => Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                children: [words, action],
              ),
            },
          ),
        ],
      ),
    );
  }
}

/// "3 newer messages in this conversation", so nobody answers what is
/// already settled, and a way to the newest. Nothing when there are none.
final class NewerMessagesLine extends StatelessWidget {
  const NewerMessagesLine({
    super.key,
    required this.controller,
    required this.message,
  });

  final MailController controller;
  final StoredMessage message;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    // A reply may arrive while the message is open.
    listenable: Listenable.merge([controller.list, controller.status]),
    builder: (context, _) {
      final newer = controller.newerInConversation(message);
      if (newer.isEmpty) return const SizedBox.shrink();
      return ReaderNotice(
        icon: AppIcons.reply,
        text: newer.length == 1
            ? '1 newer message in this conversation'
            : '${newer.length} newer messages in this conversation',
        action: CitusButton(
          variant: CitusButtonVariant.link,
          flush: true,
          onPressed: () => controller.open(newer.last),
          child: const Text('Open the newest'),
        ),
      );
    },
  );
}
