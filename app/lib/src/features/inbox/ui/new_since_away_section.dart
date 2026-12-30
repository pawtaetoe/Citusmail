// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';
import 'package:mail_sort/mail_sort.dart' show DueDates;

import '../../../core/text/numbers.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/ui/ui.dart';
import '../state/mail_controller.dart';
import '../state/new_since_away.dart';
import 'inbox_heading.dart';

/// The words of "New since you were away".
abstract final class NewSinceAwayText {
  static const title = 'New since you were away';

  /// "3 emails since 9:40 AM", "1 email since yesterday".
  static String summary(BuildContext context, AwayMail mail) {
    final emails = countOf(mail.messages.length, 'email');
    final since = mail.since;
    return since == null ? emails : '$emails ${sinceWhen(context, since)}';
  }

  /// "since 9:40 AM" today, "since yesterday", else "since Nov 2".
  static String sinceWhen(BuildContext context, DateTime when) {
    final local = when.toLocal();
    final now = NewSinceAway.clock().toLocal();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(local.year, local.month, local.day);
    final localizations = MaterialLocalizations.of(context);
    if (day == today) {
      final time = localizations.formatTimeOfDay(
        TimeOfDay.fromDateTime(local),
        alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
      );
      return 'since $time';
    }
    if (DueDates.daysBetween(day, today) == 1) return 'since yesterday';
    return 'since ${localizations.formatShortMonthDay(local)}';
  }

  /// "Also below: 2 newsletters, 1 notification" (short enough for one
  /// line on a phone), or null.
  static String? others(AwayMail mail) {
    final parts = [
      if (mail.newsletters > 0) countOf(mail.newsletters, 'newsletter'),
      if (mail.notifications > 0) countOf(mail.notifications, 'notification'),
    ];
    return parts.isEmpty ? null : 'Also below: ${parts.join(', ')}';
  }
}

/// The header of "New since you were away": stays at the top while its
/// messages scroll. What can be done with all of them is in its menu,
/// where there is room to say what each does.
final class NewSinceAwayHeader extends StatelessWidget {
  const NewSinceAwayHeader(this.mail, this.controller, {super.key});

  final AwayMail mail;
  final MailController controller;

  @override
  Widget build(BuildContext context) {
    final summary = NewSinceAwayText.summary(context, mail);
    return PinnedHeading(
      child: Semantics(
        container: true,
        explicitChildNodes: true,
        header: true,
        label: '${NewSinceAwayText.title}, $summary',
        child: InboxHeading(
          icon: AppIcons.newSinceAway,
          iconColor: Theme.of(context).colorScheme.primary,
          name: NewSinceAwayText.title,
          summary: summary,
          summaryLines: 2,
          controls: [
            CitusMenuButton(
              tooltip: 'Options for this list',
              items: [
                if (mail.unread > 0)
                  CitusMenuItem(
                    icon: AppIcons.markAllRead,
                    onSelected: controller.markAwayRead,
                    child: const Text('Mark all as read'),
                  ),
                CitusMenuItem(
                  icon: AppIcons.move,
                  onSelected: controller.doneWithAway,
                  description: 'Unread mail stays unread',
                  child: const Text('Put back in their sections'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Under the messages of "New since you were away": "Show all", and how
/// many newsletters and notifications came too.
final class NewSinceAwayFooter extends StatelessWidget {
  const NewSinceAwayFooter({
    super.key,
    required this.mail,
    required this.hidden,
    required this.onShowAll,
  });

  final AwayMail mail;

  /// Messages not shown yet.
  final int hidden;
  final VoidCallback onShowAll;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final others = NewSinceAwayText.others(mail);
    return Padding(
      padding: const EdgeInsets.fromLTRB(58, 0, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (hidden > 0)
            CitusButton(
              variant: CitusButtonVariant.link,
              onPressed: onShowAll,
              child: Text('Show all ($hidden more)'),
            ),
          if (others != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 0, 4),
              child: Text(
                others,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
