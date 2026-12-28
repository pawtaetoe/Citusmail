// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:mail_compose/mail_compose.dart';
import 'package:mail_store/mail_store.dart';

import '../../../core/text/mail_text.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/delete_confirm.dart';
import '../../../core/widgets/motion/motion.dart';
import '../../../core/widgets/ui/ui.dart';
import '../../ai/ui/ai_translate.dart';
import '../../compose/state/compose_starter.dart';
import '../../inbox/state/mail_controller.dart';
import '../../organise/ui/block_dialog.dart';
import '../../organise/ui/follow_up_sheet.dart';
import '../../organise/ui/move_dialog.dart';
import '../../organise/ui/snooze_sheet.dart';
import '../state/summaries.dart';
import 'attachment_saver.dart';
import 'original_dialog.dart';

/// The open message's actions at the bottom of a phone screen, in one
/// bar: back, Reply, archive, delete, snooze... (Reply all, Forward and
/// the less frequent ones under "More").
final class ReaderControls extends StatelessWidget {
  const ReaderControls({super.key, required this.controller});

  final MailController controller;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: controller.reader,
    builder: (context, reader, _) => switch (reader.message) {
      final message? => ListenableBuilder(
        listenable: controller.services.ai.changes,
        builder: (context, _) => ReaderToolbar(
          controller: controller,
          reader: reader,
          message: message,
          showBack: true,
          withReply: true,
        ),
      ),
      null => const SizedBox.shrink(),
    },
  );
}

/// The reader's actions. On narrow screens the less frequent ones move into
/// a "More" menu, so every button keeps a comfortable size.
final class ReaderToolbar extends StatelessWidget {
  const ReaderToolbar({
    super.key,
    required this.controller,
    required this.reader,
    required this.message,
    required this.showBack,
    this.withReply = false,
  });

  final MailController controller;
  final ReaderState reader;
  final StoredMessage message;
  final bool showBack;

  /// Reply as a labelled button after Back, and Reply all and Forward
  /// first under "More": the phone's one bar.
  final bool withReply;

  @override
  Widget build(BuildContext context) {
    final archive = controller.archiveFor(message);
    final inTrash = controller.deletesForever(message);
    final withKey = controller.services.settings.withKey;
    // Grouped by what they do: where it goes, how it's marked, the sender.
    // Replying is in the bar under the message.
    final everyday = <ToolbarAction>[
      if (controller.isInJunk(message))
        ToolbarAction(
          'Not spam',
          AppIcons.notSpam,
          () => controller.notSpam([message]),
        ),
      if (archive != null && archive.id != message.mailboxId)
        ToolbarAction(
          withKey('Archive', 'E'),
          AppIcons.archive,
          () => controller.archive([message]),
        ),
      ToolbarAction(
        inTrash ? 'Delete forever' : withKey('Move to Trash', '#'),
        inTrash ? AppIcons.deleteForever : AppIcons.delete,
        () => _delete(context, inTrash),
      ),
      if (controller.snoozedUntil(message) != null) ...[
        ToolbarAction(
          'Unsnooze',
          AppIcons.unsnooze,
          () => controller.unsnooze([message]),
        ),
        ToolbarAction(
          withKey('Change snooze time', 'B'),
          AppIcons.snooze,
          () => SnoozeSheet.show(context, controller, [message]),
        ),
      ] else if (controller.canSnooze(message))
        ToolbarAction(
          withKey('Snooze', 'B'),
          AppIcons.snooze,
          () => SnoozeSheet.show(context, controller, [message]),
        ),
      if (controller.canFollowUp(message))
        ToolbarAction(
          controller.followUpFor(message) == null
              ? 'Remind me if no reply'
              : 'Change reminder',
          AppIcons.remind,
          () => FollowUpSheet.show(context, controller, message),
        ),
      ToolbarAction(
        withKey('Move to folder', 'V'),
        AppIcons.move,
        () => MoveDialog.show(context, controller, [message]),
      ),
      ToolbarAction(
        withKey(message.flags.flagged ? 'Unpin' : 'Pin', 'S'),
        message.flags.flagged ? AppIcons.pinOn : AppIcons.pinOff,
        () => controller.togglePin([message]),
        color: message.flags.flagged ? MailText.pinColor : null,
        group: 1,
      ),
      ToolbarAction(
        withKey(message.flags.seen ? 'Mark as unread' : 'Mark as read', 'U'),
        message.flags.seen ? AppIcons.markUnread : AppIcons.markRead,
        () => controller.toggleRead([message]),
        group: 1,
      ),
      if (controller.canReportSpam(message))
        ToolbarAction(
          'Report spam',
          AppIcons.junk,
          () => controller.reportSpam([message]),
          group: 2,
        ),
      if (controller.blockFor(message) case final block?)
        ToolbarAction(
          'Unblock sender',
          AppIcons.unblock,
          () => controller.unblock(block),
          group: 2,
        )
      else if (controller.canBlock(message))
        ToolbarAction(
          'Block sender',
          AppIcons.block,
          () => BlockDialog.show(context, controller, message),
          group: 2,
        ),
      // The AI assistant, when the user turned summaries on.
      if (reader is ReaderReady && controller.services.summaries.available)
        ..._summaryActions(),
      if (reader is ReaderReady && AiTranslate.isOn(controller))
        ToolbarAction(
          'Translate',
          AppIcons.translate,
          () => AiTranslate.run(context, controller, reader as ReaderReady),
          group: 3,
        ),
      // The whole message, as the server sent it.
      if (reader is ReaderReady) ...[
        ToolbarAction(
          'Forward as attachment',
          AppIcons.forwardAsAttachment,
          () => controller.forwardAsAttachment(reader as ReaderReady),
          group: 3,
          rare: true,
        ),
        ToolbarAction(
          'Save as .eml',
          AppIcons.save,
          () => _saveEml(context),
          group: 3,
          rare: true,
        ),
        ToolbarAction(
          'Show original',
          AppIcons.original,
          () => _showOriginal(context),
          group: 3,
          rare: true,
        ),
      ],
    ];
    final actions = [
      for (final a in everyday)
        if (!a.rare) a,
    ];
    final rare = [
      for (final a in everyday)
        if (a.rare) a,
    ];
    final ready = reader is ReaderReady ? reader as ReaderReady : null;
    final replying = withReply && ready != null;
    // Several people: "Reply all" beside Reply, so nobody is left out.
    final replyingAll =
        replying && controller.services.replies.hasOthers(ready.message);
    return LayoutBuilder(
      builder: (context, constraints) {
        // Back button (+ Reply) + as many 48dp buttons (and 17dp group
        // rules) as fit; the rest in "More".
        int fitting(double room) {
          var used = 0.0;
          for (final (i, a) in actions.indexed) {
            used += 48 + (i > 0 && actions[i - 1].group != a.group ? 17 : 0);
            if (used > room) return i;
          }
          return actions.length;
        }

        // Padding, Back, and Reply (its label at the theme's size).
        final room =
            constraints.maxWidth -
            16 -
            48 -
            (replying ? 132 : 0) -
            (replyingAll ? 48 : 0);
        final all =
            !replying && rare.isEmpty && fitting(room) == actions.length;
        final shown = all
            ? actions
            : actions
                  .take(fitting(room - 48).clamp(1, actions.length))
                  .toList();
        final more = [
          if (replying) ...[
            if (!replyingAll)
              ToolbarAction(
                withKey('Reply all', 'A'),
                AppIcons.replyAll,
                () => controller.replyAll(ready),
              ),
            ToolbarAction(
              withKey('Forward', 'F'),
              AppIcons.forward,
              () => controller.forward(ready),
            ),
          ],
          ...actions.skip(shown.length),
          ...rare,
        ];
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Row(
            children: [
              CitusButton.icon(
                tooltip: showBack ? 'Back (Esc)' : 'Close (Esc)',
                icon: showBack ? AppIcons.back : AppIcons.close,
                onPressed: controller.closeMessage,
              ),
              if (replying)
                CitusButton(
                  key: const ValueKey('reply'),
                  tooltip: withKey('Reply', 'R'),
                  variant: CitusButtonVariant.secondary,
                  icon: AppIcons.reply,
                  onPressed: () => controller.reply(ready),
                  child: const Text('Reply'),
                ),
              if (replyingAll)
                IconButton(
                  key: const ValueKey('reply-all'),
                  tooltip: withKey('Reply all', 'A'),
                  icon: const Icon(AppIcons.replyAll),
                  onPressed: () => controller.replyAll(ready),
                ),
              const Spacer(),
              for (final (i, a) in shown.indexed) ...[
                if (i > 0 && shown[i - 1].group != a.group)
                  const SizedBox(height: 24, child: VerticalDivider(width: 17)),
                IconButton(
                  tooltip: a.label,
                  icon: Icon(a.icon, color: a.color),
                  onPressed: a.onPressed,
                ),
              ],
              if (more.isNotEmpty)
                CitusMenuButton(
                  items: [
                    for (final a in more)
                      CitusMenuItem(
                        icon: a.icon,
                        onSelected: a.onPressed,
                        child: Text(a.label),
                      ),
                  ],
                ),
            ],
          ),
        );
      },
    );
  }

  /// "Summarise", and "Summarise conversation" when the email is part
  /// of one.
  List<ToolbarAction> _summaryActions() {
    final summaries = controller.services.summaries;
    final emails = summaries.conversationOf(message).length;
    return [
      ToolbarAction(
        'Summarise',
        AppIcons.summarise,
        () => summaries.ask(message, SummaryScope.message),
        group: 3,
      ),
      if (emails > 1)
        ToolbarAction(
          'Summarise conversation ($emails emails)',
          AppIcons.summarise,
          () => summaries.ask(message, SummaryScope.conversation),
          group: 3,
        ),
    ];
  }

  /// Saves the message to Downloads as an .eml file, which any mail app
  /// opens.
  Future<void> _saveEml(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final raw = controller.rawMessage(message);
    if (raw == null) return _needsWholeMessage(messenger);
    try {
      final file = await AttachmentSaver.saveBytes(
        ReplyBuilder.emlName(message.subject),
        raw,
      );
      messenger.showNotice('Saved to ${file.path}');
    } on Object {
      messenger.showNotice('Couldn\'t save the message.');
    }
  }

  /// The message's headers and source as text, to check where it really
  /// came from. Shown as plain text: nothing in it is run or loaded.
  Future<void> _showOriginal(BuildContext context) async {
    final raw = controller.rawMessage(message);
    if (raw == null) return _needsWholeMessage(ScaffoldMessenger.of(context));
    const shown = 512 * 1024;
    final text = utf8.decode(
      raw.length > shown ? raw.sublist(0, shown) : raw,
      allowMalformed: true,
    );
    await showDialog<void>(
      context: context,
      builder: (context) => OriginalDialog(
        text: text,
        cut: raw.length > shown,
        onSave: () => _saveEml(context),
      ),
    );
  }

  /// Only the text of the message is on the device ("Available
  /// offline"): what needs the whole one says so.
  void _needsWholeMessage(ScaffoldMessengerState messenger) {
    if (!controller.isTextOnly(message)) return;
    messenger.showNotice(ComposeStarter.needsWholeMessage);
  }

  Future<void> _delete(BuildContext context, bool forever) async {
    if (forever && !await confirmDeleteForever(context)) return;
    controller.delete([message]);
  }
}

final class ToolbarAction {
  const ToolbarAction(
    this.label,
    this.icon,
    this.onPressed, {
    this.color,
    this.group = 0,
    this.rare = false,
  });

  final String label;
  final IconData icon;
  final VoidCallback onPressed;
  final Color? color;

  /// Neighbouring actions with different groups get a rule between them.
  final int group;

  /// Seldom needed: always under "More", so the bar shows the everyday
  /// actions only.
  final bool rare;
}
