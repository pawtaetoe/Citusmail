// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';
import 'package:mail_sort/mail_sort.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/avatar.dart';
import '../../../core/widgets/stacking_row.dart';
import '../../../core/widgets/ui/ui.dart';
import '../../../services/reminders.dart';
import '../state/prices.dart';

/// One subscription: name, cadence and next charge, price; opens to its
/// receipts.
final class SubscriptionTile extends StatelessWidget {
  const SubscriptionTile({
    super.key,
    required this.subscription,
    required this.today,
    required this.onSelect,
    this.soon = false,
  });

  final Subscription subscription;
  final DateTime today;

  /// Opens the subscription's page (its receipts).
  final VoidCallback onSelect;
  final bool soon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final s = subscription;
    final ended = s.status != SubscriptionStatus.active;
    final material = MaterialLocalizations.of(context);
    String date(DateTime d) => material.formatMediumDate(d.toLocal());
    // A calendar day (UTC midnight): its own date in every zone.
    String day(DateTime d) =>
        material.formatMediumDate(DateTime(d.year, d.month, d.day));

    final details = <String>[
      s.period?.label ?? Prices.cadence(s.cadence),
      switch (s.status) {
        SubscriptionStatus.cancelled when s.endsOn != null =>
          'Cancelled, access until ${day(s.endsOn!)}',
        SubscriptionStatus.cancelled => 'Cancelled',
        SubscriptionStatus.lapsed when s.lastCharge != null =>
          'Last charged ${date(s.lastCharge!)}',
        SubscriptionStatus.lapsed => 'Probably ended',
        SubscriptionStatus.active when s.nextCharge != null =>
          'Next charge about ${day(s.nextCharge!)}',
        SubscriptionStatus.active when s.lastCharge != null =>
          'Last charged ${date(s.lastCharge!)}',
        SubscriptionStatus.active => 'Active',
      },
    ];
    final days = s.daysToNextCharge(today);

    return CitusCard(
      margin: const EdgeInsets.symmetric(vertical: 4),
      padding: EdgeInsets.zero,
      child: StackingTile(
        key: ValueKey('subscription-${s.company}'),
        contentPadding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
        onTap: onSelect,
        leading: Opacity(
          opacity: ended ? 0.6 : 1,
          child: Avatar(name: s.name, address: s.biller),
        ),
        title: StackingText(s.name, style: theme.textTheme.titleSmall),
        subtitle: Text(
          details.join(' · '),
          style: theme.textTheme.bodySmall?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    s.amount == null
                        ? '—'
                        : '${s.variable ? '~' : ''}${Prices.format(s.amount!)}',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontFeatures: const [FontFeature.tabularFigures()],
                      color: ended ? colors.onSurfaceVariant : null,
                    ),
                  ),
                  if (soon && days != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: CitusBadge(
                        days <= 0
                            ? 'today'
                            : days == 1
                            ? 'tomorrow'
                            : 'in $days days',
                        tone: BadgeTone.accent,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 4),
            const Icon(AppIcons.chevron),
          ],
        ),
      ),
    );
  }
}

/// A bill due, a free trial ending or a renewal: the date, the amount, and
/// "Done" / "Not needed". Opens its email.
final class ReminderTile extends StatelessWidget {
  const ReminderTile({
    super.key,
    required this.reminder,
    required this.now,
    required this.onOpen,
    required this.onDismiss,
  });

  final Reminder reminder;
  final DateTime now;
  final VoidCallback onOpen;

  /// "Done" or "Not needed": no longer shown or notified.
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final r = reminder;
    final days = r.daysFrom(now);
    final amount = r.amount;
    final (IconData icon, String what) = switch (r.kind) {
      ReminderKind.billDue => (AppIcons.bill, 'Bill'),
      ReminderKind.trialEnds => (AppIcons.noReply, 'Free trial'),
      ReminderKind.renewal => (AppIcons.subscriptions, 'Renewal'),
      ReminderKind.returnBy => (AppIcons.returns, 'Return'),
      ReminderKind.appointment => (AppIcons.appointments, 'Appointment'),
    };
    final overdue = days < 0;
    return CitusCard(
      margin: const EdgeInsets.symmetric(vertical: 4),
      padding: EdgeInsets.zero,
      child: StackingTile(
        key: ValueKey('reminder-${r.key}'),
        contentPadding: const EdgeInsets.fromLTRB(16, 6, 0, 6),
        onTap: onOpen,
        leading: Avatar(
          name: r.name,
          address: SubscriptionFinder.billerOfKey(r.company),
        ),
        title: StackingText(r.name, style: theme.textTheme.titleSmall),
        subtitle: Text.rich(
          TextSpan(
            children: [
              WidgetSpan(
                alignment: PlaceholderAlignment.middle,
                child: Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: Icon(
                    icon,
                    size: 14,
                    color: colors.onSurfaceVariant,
                    semanticLabel: what,
                  ),
                ),
              ),
              TextSpan(text: ReminderWords.detail(r, now)),
            ],
          ),
          style: theme.textTheme.bodySmall?.copyWith(
            color: overdue ? colors.error : colors.onSurfaceVariant,
          ),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  // A trial's price is in its line; it costs nothing yet.
                  if (amount != null && r.kind != ReminderKind.trialEnds)
                    Text(
                      Prices.format(amount),
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: CitusBadge(
                      ReminderWords.when(days),
                      tone: overdue
                          ? BadgeTone.danger
                          : days <= 3
                          ? BadgeTone.accent
                          : BadgeTone.neutral,
                    ),
                  ),
                ],
              ),
            ),
            CitusMenuButton(
              tooltip: 'Done or not needed',
              items: [
                CitusMenuItem(
                  icon: AppIcons.done,
                  onSelected: onDismiss,
                  child: Text(
                    r.kind == ReminderKind.billDue
                        ? 'Done, it\'s paid'
                        : 'Done',
                  ),
                ),
                CitusMenuItem(
                  icon: AppIcons.notNeeded,
                  onSelected: onDismiss,
                  child: const Text('Not needed'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
