// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';
import 'package:mail_sync/mail_sync.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/theme/citusmail_theme.dart';
import '../../../core/widgets/avatar.dart';
import '../../../core/widgets/stacking_row.dart';
import '../../../core/widgets/ui/ui.dart';
import '../../inbox/state/mail_controller.dart';
import '../../inbox/state/message_list_model.dart';
import '../state/follow_up_times.dart';
import 'follow_up_sheet.dart';

/// "No reply yet" at the top of the Smart Inbox: sent mail that got no
/// answer in time, each with Done.
final class NoReplySection extends StatelessWidget {
  const NoReplySection({
    super.key,
    required this.rows,
    required this.controller,
  });

  final List<FollowUpRow> rows;
  final MailController controller;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _Heading(
        icon: AppIcons.noReply,
        title: 'No reply yet',
        detail: rows.length == 1
            ? '1 email you sent'
            : '${rows.length} emails you sent',
      ),
      for (final row in rows) FollowUpTile(row: row, controller: controller),
      const SizedBox(height: 4),
    ],
  );
}

/// "Waiting for a reply": every follow-up, those back with "No reply yet"
/// first, then the ones waiting, soonest first.
final class FollowUpsView extends StatelessWidget {
  const FollowUpsView({super.key, required this.controller, this.endSpace = 0});

  final MailController controller;

  // Room after the last row for a floating button.
  final double endSpace;

  @override
  Widget build(BuildContext context) {
    final rows = controller.list.followUps;
    final colors = Theme.of(context).colorScheme;
    if (rows.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(AppIcons.noReply, size: 40, color: colors.outlineVariant),
              const SizedBox(height: 12),
              Text(
                'Nothing is waiting for a reply. When you send an email, '
                'choose “Remind me if no reply” to have it come back if '
                'nobody answers.',
                textAlign: TextAlign.center,
                style: TextStyle(color: colors.onSurfaceVariant),
              ),
            ],
          ),
        ),
      );
    }
    final back = [
      for (final r in rows)
        if (r.followUp.returned) r,
    ];
    final waiting = [
      for (final r in rows)
        if (!r.followUp.returned) r,
    ];
    return ListView(
      padding: EdgeInsets.only(bottom: 24 + endSpace),
      children: [
        if (back.isNotEmpty) ...[
          const _Heading(
            icon: AppIcons.noReply,
            title: 'No reply yet',
            detail: 'Also at the top of your inbox',
          ),
          for (final r in back) FollowUpTile(row: r, controller: controller),
        ],
        if (waiting.isNotEmpty) ...[
          _Heading(
            icon: AppIcons.waiting,
            title: 'Waiting',
            detail: waiting.length == 1
                ? '1 email'
                : '${waiting.length} emails',
          ),
          for (final r in waiting) FollowUpTile(row: r, controller: controller),
        ],
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
          child: Text(
            'A reply in the conversation ends the reminder by itself. Your '
            'own replies and out-of-office replies don\'t count. Reminders '
            'stay on this device.',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: colors.onSurfaceVariant),
          ),
        ),
      ],
    );
  }
}

/// A heading shaped like a section header: icon, name, a short detail.
final class _Heading extends StatelessWidget {
  const _Heading({
    required this.icon,
    required this.title,
    required this.detail,
  });

  final IconData icon;
  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Semantics(
      header: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 10, 16, 4),
        child: Row(
          children: [
            SizedBox(
              width: 36,
              child: Icon(
                icon,
                size: 18,
                color: FollowUpColors.of(context).accent,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: theme.textTheme.titleSmall),
                  Text(
                    detail,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                      height: 1.3,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

enum _Action { remindAgain, notNeeded, changeTime, cancel }

/// One follow-up: who it went to, the subject, when it was sent or when
/// it comes back. Back with "No reply yet": Done (and Remind me again or
/// Not needed in the menu). Waiting: Change time and Cancel. Opens the
/// sent message when it is on the device.
final class FollowUpTile extends StatelessWidget {
  const FollowUpTile({super.key, required this.row, required this.controller});

  final FollowUpRow row;
  final MailController controller;

  FollowUp get _f => row.followUp;

  Future<void> _act(BuildContext context, _Action action) async {
    switch (action) {
      case _Action.notNeeded || _Action.cancel:
        controller.endFollowUp(_f);
      case _Action.remindAgain || _Action.changeTime:
        final m = row.message;
        final picked = await FollowUpSheet.pick(
          context,
          current: _f.returned ? null : _f.due,
        );
        if (picked == null || !context.mounted) return;
        final at = picked.at;
        if (at == null) {
          controller.endFollowUp(_f);
        } else if (m != null) {
          controller.remindIfNoReply(
            m,
            at,
            FollowUpSheet.remindsAt(context, at),
          );
        } else {
          controller.followUps.remind(_f.copyWith(due: at.toUtc()));
          controller.refresh();
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final muted = colors.onSurfaceVariant;
    final accent = FollowUpColors.of(context).accent;
    final now = FollowUpTimes.clock();
    final returned = _f.returned;
    final who = FollowUpWords.recipients(_f);
    final first = _f.recipients.firstOrNull;
    final message = row.message;
    final open = message != null && controller.selected?.id == message.id;
    final when = returned
        ? FollowUpWords.sent(_f, now)
        // Short enough for a phone row; the heading says it's waiting.
        : 'Reminds you ${FollowUpSheet.describe(context, _f.due)}';
    return Semantics(
      label: [
        'To $who',
        FollowUpWords.subject(_f),
        if (returned) 'No reply yet',
        when,
      ].join('. '),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        child: Material(
          key: ValueKey('follow-up-${_f.messageId}'),
          color: open ? ListColors.of(context).selected : Colors.transparent,
          borderRadius: BorderRadius.circular(CitusTokens.radiusControl),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: message == null ? null : () => controller.open(message),
            child: CitusEdgeRing(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 4, 10),
                child: StackingRow(
                  gap: CitusSpace.m,
                  trailingGap: 0,
                  stackedEnd: CitusSpace.m,
                  leading: Avatar(
                    name: first?.displayName ?? first?.address ?? '?',
                    address: first?.address ?? '',
                  ),
                  body: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Builder(
                        builder: (context) {
                          final name = StackingText(
                            'To $who',
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: returned
                                  ? FontWeight.w600
                                  : FontWeight.w500,
                            ),
                          );
                          const badge = NoReplyBadge();
                          if (!returned) return name;
                          return StackingRow.stackedOf(context)
                              ? Wrap(
                                  spacing: CitusSpace.s,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [name, badge],
                                )
                              : Row(
                                  spacing: CitusSpace.s,
                                  children: [
                                    Flexible(child: name),
                                    badge,
                                  ],
                                );
                        },
                      ),
                      StackingText(
                        FollowUpWords.subject(_f),
                        style: theme.textTheme.bodyMedium,
                      ),
                      Row(
                        children: [
                          Icon(
                            returned ? AppIcons.sent : AppIcons.reminder,
                            size: 13,
                            color: returned ? muted : accent,
                          ),
                          const SizedBox(width: 4),
                          Flexible(
                            child: StackingText(
                              when,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: returned ? muted : accent,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (returned)
                        CitusButton(
                          variant: CitusButtonVariant.link,
                          onPressed: () => controller.endFollowUp(_f),
                          child: const Text('Done'),
                        )
                      else
                        CitusButton.icon(
                          tooltip: 'Cancel reminder',
                          icon: AppIcons.close,
                          onPressed: () => controller.endFollowUp(_f),
                        ),
                      CitusMenuButton(
                        tooltip: 'Reminder options',
                        items: [
                          for (final (action, icon, label)
                              in returned
                                  ? const [
                                      (
                                        _Action.remindAgain,
                                        AppIcons.remind,
                                        'Remind me again…',
                                      ),
                                      (
                                        _Action.notNeeded,
                                        AppIcons.notNeeded,
                                        'Not needed',
                                      ),
                                    ]
                                  : const [
                                      (
                                        _Action.changeTime,
                                        AppIcons.reminder,
                                        'Change time…',
                                      ),
                                      (
                                        _Action.cancel,
                                        AppIcons.remindOff,
                                        'Cancel reminder',
                                      ),
                                    ])
                            CitusMenuItem(
                              icon: icon,
                              onSelected: () => _act(context, action),
                              child: Text(label),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// "No reply yet" beside sent mail that came back.
final class NoReplyBadge extends StatelessWidget {
  const NoReplyBadge({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = FollowUpColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: colors.badge,
        borderRadius: BorderRadius.circular(CitusTokens.radiusMark),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(AppIcons.noReply, size: 12, color: colors.onBadge),
          const SizedBox(width: 3),
          Text(
            'No reply yet',
            style: theme.textTheme.labelSmall?.copyWith(
              color: colors.onBadge,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}
