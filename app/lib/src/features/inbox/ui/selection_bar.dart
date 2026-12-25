// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/theme/citusmail_theme.dart';
import '../../../core/widgets/delete_confirm.dart';
import '../../../core/widgets/ui/ui.dart';
import '../../ai/ui/ai_tidy_sheet.dart';
import '../../organise/ui/move_dialog.dart';
import '../../organise/ui/snooze_sheet.dart';
import '../state/mail_controller.dart';
import '../state/mail_location.dart';

/// Phones: the actions for the selected messages, at the bottom of the
/// screen; those that don't fit are under "More".
final class MessageSelectionControls extends StatelessWidget {
  const MessageSelectionControls({super.key, required this.controller});

  final MailController controller;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: controller.selection,
    builder: (context, selected, _) => ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 60),
      child: SelectionBar(
        controller: controller,
        count: selected.length,
        fit: true,
      ),
    ),
  );
}

/// Shown while messages are selected: what can be done to all of them.
final class SelectionBar extends StatelessWidget {
  const SelectionBar({
    super.key,
    required this.controller,
    required this.count,
    this.withTidy = false,
    this.fit = false,
  });

  final MailController controller;
  final int count;

  /// "Ask AI to tidy" here too (wide screens, where this bar takes the
  /// header's place; on phones the header above keeps it).
  final bool withTidy;

  /// Phones: as many actions as fit, the rest under "More".
  final bool fit;

  @override
  Widget build(BuildContext context) {
    final targets = controller.targets;
    final allRead = targets.every((m) => m.flags.seen);
    final allPinned = targets.every((m) => m.flags.flagged);
    final snoozed = controller.location.value is SnoozedLocation;
    final canSnooze = targets.isNotEmpty && targets.every(controller.canSnooze);
    final oneAccount = targets.map((m) => m.accountId).toSet().length == 1;
    // In Trash, or an account without one: deleting is for good, so ask.
    final forever = targets.any(controller.deletesForever);
    final selectAll = SelectionAction(
      'Select all shown',
      AppIcons.selectAll,
      controller.selectAllVisible,
    );
    // On phones, the everyday actions come first.
    final actions = [
      if (!fit) selectAll,
      SelectionAction(
        'Archive (E)',
        AppIcons.archive,
        () => controller.archive(targets),
      ),
      SelectionAction(
        forever ? 'Delete forever' : 'Move to Trash (#)',
        forever ? AppIcons.deleteForever : AppIcons.delete,
        () async {
          if (forever &&
              !await confirmDeleteForever(context, count: targets.length)) {
            return;
          }
          controller.delete(targets);
        },
      ),
      if (snoozed)
        SelectionAction(
          'Unsnooze',
          AppIcons.unsnooze,
          () => controller.unsnooze(targets),
        ),
      if (canSnooze)
        SelectionAction(
          snoozed ? 'Change snooze time (B)' : 'Snooze (B)',
          AppIcons.snooze,
          () => SnoozeSheet.show(context, controller, targets),
        ),
      SelectionAction(
        allRead ? 'Mark as unread (U)' : 'Mark as read (U)',
        allRead ? AppIcons.markUnread : AppIcons.markRead,
        () => controller.toggleRead(targets),
      ),
      SelectionAction(
        allPinned ? 'Unpin (S)' : 'Pin (S)',
        allPinned ? AppIcons.pinOn : AppIcons.pinOff,
        () => controller.togglePin(targets),
      ),
      if (oneAccount)
        SelectionAction(
          'Move to folder (V)',
          AppIcons.move,
          () => MoveDialog.show(context, controller, targets),
        ),
      if (fit) selectAll,
    ];
    Widget bar(List<Widget> buttons) => Container(
      color: ListColors.of(context).checked,
      padding: const EdgeInsets.fromLTRB(4, 0, 8, 0),
      child: Row(
        children: [
          CitusButton.icon(
            tooltip: 'Cancel selection (Esc)',
            icon: AppIcons.close,
            onPressed: controller.clearSelection,
          ),
          Expanded(
            child: Text(
              '$count selected',
              maxLines: fit ? 1 : null,
              overflow: fit ? TextOverflow.ellipsis : null,
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
          ...buttons,
        ],
      ),
    );
    if (!fit) {
      return bar([
        for (final action in actions) action.button(),
        if (withTidy) AiTidyButton(controller: controller),
      ]);
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        // Cancel and the count (wider with larger text) first, then a
        // button for each action that fits, one of them More if not all
        // do.
        const button = 48.0;
        final count = MediaQuery.textScalerOf(context).scale(96);
        final room = ((constraints.maxWidth - 12 - button - count) / button)
            .floor();
        final shown = room >= actions.length
            ? actions
            : actions.take((room - 1).clamp(0, actions.length)).toList();
        final more = actions.skip(shown.length).toList();
        return bar([
          for (final action in shown) action.button(),
          if (more.isNotEmpty)
            CitusMenuButton(
              items: [
                for (final action in more)
                  CitusMenuItem(
                    icon: action.icon,
                    onSelected: action.onPressed,
                    child: Text(action.label),
                  ),
              ],
            ),
        ]);
      },
    );
  }
}

/// One of the selection bar's actions: a button, or a line under More.
final class SelectionAction {
  const SelectionAction(this.label, this.icon, this.onPressed);

  final String label;
  final IconData icon;
  final VoidCallback onPressed;

  Widget button() =>
      CitusButton.icon(tooltip: label, icon: icon, onPressed: onPressed);
}
