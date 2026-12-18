// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';
import 'package:mail_compose/mail_compose.dart';
import 'package:mail_store/mail_store.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/ui/ui.dart';
import '../../compose/state/send_later_times.dart';
import '../../compose/ui/send_later_sheet.dart';
import '../state/mail_controller.dart';
import '../state/outbox_summary.dart';

final class OutboxTile extends StatefulWidget {
  const OutboxTile({super.key, required this.entry, required this.controller});

  final OutboxEntry entry;
  final MailController controller;

  @override
  State<OutboxTile> createState() => _OutboxTileState();
}

final class _OutboxTileState extends State<OutboxTile> {
  late OutboxSummary _summary = OutboxSummary.of(widget.entry);

  @override
  void didUpdateWidget(OutboxTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.entry.data, widget.entry.data)) {
      _summary = OutboxSummary.of(widget.entry);
    }
  }

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    final controller = widget.controller;
    final theme = Theme.of(context);
    final failed = entry.state == OutboxState.failed;
    final scheduled = ScheduledSend.of(entry);
    final now = SendLaterTimes.clock();
    final waiting = scheduled != null && scheduled.waitingAt(now);
    final status = switch (entry) {
      _ when failed =>
        'Not sent: ${entry.lastError ?? 'the server refused it'}',
      _ when entry.lastError != null => 'Will try again: ${entry.lastError}',
      _ when waiting => SendLaterSheet.sendsAt(context, scheduled.at),
      _ when scheduled != null =>
        'Was due ${SendLaterSheet.describe(context, scheduled.at)}, '
            'sending now…',
      _ when entry.notBefore.isAfter(now) => 'Sending shortly…',
      _ => 'Waiting to send…',
    };
    return ListTile(
      key: ValueKey('outbox-${entry.id}'),
      leading: Icon(
        failed
            ? AppIcons.problem
            : waiting
            ? AppIcons.time
            : AppIcons.sendLater,
        color: failed ? theme.colorScheme.error : theme.colorScheme.primary,
      ),
      title: Text(
        _summary.hasSubject ? _summary.subject! : '(no subject)',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        [
          if (_summary.to.isNotEmpty) 'To ${_summary.to.join(', ')}',
          status,
        ].join('\n'),
        style: TextStyle(color: failed ? theme.colorScheme.error : null),
      ),
      isThreeLine: true,
      trailing: failed
          ? Wrap(
              children: [
                CitusButton.icon(
                  tooltip: 'Try again',
                  icon: AppIcons.retry,
                  onPressed: () => controller.retrySend(entry),
                ),
                CitusButton.icon(
                  tooltip: 'Delete',
                  icon: AppIcons.delete,
                  onPressed: () => controller.discardSend(entry),
                ),
              ],
            )
          : waiting
          ? _ScheduledMenu(scheduled: scheduled, controller: controller)
          : null,
    );
  }
}

enum _ScheduledAction { sendNow, changeTime, edit, cancel }

/// What can be done with a message waiting for its time.
final class _ScheduledMenu extends StatelessWidget {
  const _ScheduledMenu({required this.scheduled, required this.controller});

  final ScheduledSend scheduled;
  final MailController controller;

  Future<void> _act(BuildContext context, _ScheduledAction action) async {
    switch (action) {
      case _ScheduledAction.sendNow:
        controller.sendScheduledNow(scheduled);
      case _ScheduledAction.changeTime:
        final at = await SendLaterSheet.pick(context, current: scheduled.at);
        if (at == null || !context.mounted) return;
        controller.rescheduleSend(
          scheduled,
          at,
          SendLaterSheet.sendsAt(context, at),
        );
      case _ScheduledAction.edit:
        controller.editScheduled(scheduled);
      case _ScheduledAction.cancel:
        controller.cancelScheduled(scheduled);
    }
  }

  @override
  Widget build(BuildContext context) => CitusMenuButton(
    tooltip: 'Scheduled message options',
    items: [
      for (final (action, icon, label, description) in const [
        (_ScheduledAction.sendNow, AppIcons.send, 'Send now', null),
        (_ScheduledAction.changeTime, AppIcons.time, 'Change time', null),
        (
          _ScheduledAction.edit,
          AppIcons.compose,
          'Edit',
          'Back to a draft; not sent until you send it',
        ),
        (
          _ScheduledAction.cancel,
          AppIcons.cancelSend,
          'Cancel sending',
          'Moves it to Drafts',
        ),
      ])
        CitusMenuItem(
          icon: icon,
          description: description,
          onSelected: () => _act(context, action),
          child: Text(label),
        ),
    ],
  );
}

/// Above the Outbox list while it holds scheduled messages: what it takes
/// for them to go out, and that they stay on this device.
final class SendLaterNote extends StatelessWidget {
  const SendLaterNote({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 12, 12, 4),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(CitusTokens.radiusCard),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            AppIcons.info,
            size: 20,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              SendLaterSheet.outboxNote,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
