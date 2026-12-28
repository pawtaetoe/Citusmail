// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:mail_store/mail_store.dart';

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
        everydayFirst: true,
      ),
    ),
  );
}

/// Actions for the selection; those that don't fit are under "More".
final class SelectionBar extends StatelessWidget {
  const SelectionBar({
    super.key,
    required this.controller,
    required this.count,
    this.withTidy = false,
    this.everydayFirst = false,
  });

  final MailController controller;
  final int count;

  /// "Ask AI to tidy" here too (wide screens, where this bar takes the
  /// header's place; on phones the header above keeps it).
  final bool withTidy;

  /// Phones: "Select all" comes last, even when all fit.
  final bool everydayFirst;

  static const _padding = EdgeInsets.fromLTRB(4, 0, 8, 0);

  /// Asks first where [targets] or some of them would go for good.
  Future<void> _delete(
    BuildContext context,
    List<StoredMessage> targets,
  ) async {
    final forever = targets.where(controller.deletesForever).length;
    if (forever > 0 &&
        !await confirmDeleteForever(
          context,
          count: forever,
          toTrash: targets.length - forever,
        )) {
      return;
    }
    controller.delete(targets);
  }

  @override
  Widget build(BuildContext context) {
    final targets = controller.targets;
    final allRead = targets.every((m) => m.flags.seen);
    final allPinned = targets.every((m) => m.flags.flagged);
    final snoozed = controller.location.value is SnoozedLocation;
    final canSnooze = targets.isNotEmpty && targets.every(controller.canSnooze);
    final oneAccount = targets.map((m) => m.accountId).toSet().length == 1;
    // In Trash, or an account without one: deleting is for good.
    final forever = targets.where(controller.deletesForever).length;
    final allForever = forever > 0 && forever == targets.length;
    final selectAll = SelectionAction(
      'Select all shown',
      AppIcons.selectAll,
      controller.selectAllVisible,
    );
    final withKey = controller.services.settings.withKey;
    final everyday = [
      SelectionAction(
        withKey('Archive', 'E'),
        AppIcons.archive,
        () => controller.archive(targets),
      ),
      SelectionAction(
        allForever
            ? 'Delete forever'
            : forever > 0
            ? 'Delete'
            : withKey('Move to Trash', '#'),
        allForever ? AppIcons.deleteForever : AppIcons.delete,
        () => unawaited(_delete(context, targets)),
      ),
      if (snoozed)
        SelectionAction(
          'Unsnooze',
          AppIcons.unsnooze,
          () => controller.unsnooze(targets),
        ),
      if (canSnooze)
        SelectionAction(
          withKey(snoozed ? 'Change snooze time' : 'Snooze', 'B'),
          AppIcons.snooze,
          () => SnoozeSheet.show(context, controller, targets),
        ),
      if (oneAccount)
        SelectionAction(
          withKey('Move to folder', 'V'),
          AppIcons.move,
          () => MoveDialog.show(context, controller, targets),
        ),
      SelectionAction(
        withKey(allPinned ? 'Unpin' : 'Pin', 'S'),
        allPinned ? AppIcons.pinOn : AppIcons.pinOff,
        () => controller.togglePin(targets),
      ),
      SelectionAction(
        withKey(allRead ? 'Mark as unread' : 'Mark as read', 'U'),
        allRead ? AppIcons.markUnread : AppIcons.markRead,
        () => controller.toggleRead(targets),
      ),
      if (targets.any(controller.canReportSpam))
        SelectionAction(
          'Report spam',
          AppIcons.junk,
          () => controller.reportSpam(targets),
        )
      else if (targets.any(controller.isInJunk))
        SelectionAction(
          'Not spam',
          AppIcons.notSpam,
          () => controller.notSpam(targets),
        ),
    ];
    // The tidy button comes and goes with its setting.
    return ValueListenableBuilder(
      valueListenable: controller.services.ai.changes,
      builder: (context, _, _) => LayoutBuilder(
        builder: (context, constraints) {
          // - Cancel, count and tidy take their room first.
          // - Then a button per action that fits, one being More if needed.
          final tokens = CitusTokens.of(context);
          final button = tokens.dense
              ? tokens.height()
              : kMinInteractiveDimension;
          final tidy = withTidy && AiTidyButton.isShown(controller);
          final countRoom = MediaQuery.textScalerOf(context).scale(96);
          final slots =
              ((constraints.maxWidth - _padding.horizontal - countRoom) /
                      button)
                  .floor() -
              1;
          final tidyBeside = tidy && slots > 1;
          final room = tidyBeside ? slots - 1 : slots;
          final all = room > everyday.length;
          final actions = [
            if (!everydayFirst && all) selectAll,
            ...everyday,
            if (everydayFirst || !all) selectAll,
            if (tidy && !tidyBeside)
              SelectionAction(
                AiTidyButton.label,
                AppIcons.assistant,
                () => unawaited(AiTidySheet.show(context, controller)),
              ),
          ];
          final shown = all ? actions.length : max(0, room - 1);
          return Container(
            color: ListColors.of(context).checked,
            padding: _padding,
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
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                for (final action in actions.take(shown)) action.button(),
                if (!all)
                  CitusMenuButton(
                    items: [
                      for (final action in actions.skip(shown))
                        CitusMenuItem(
                          icon: action.icon,
                          onSelected: action.onPressed,
                          child: Text(action.label),
                        ),
                    ],
                  ),
                if (tidyBeside) AiTidyButton(controller: controller),
              ],
            ),
          );
        },
      ),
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
