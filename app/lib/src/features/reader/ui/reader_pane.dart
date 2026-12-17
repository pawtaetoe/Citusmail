// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mail_compose/mail_compose.dart';
import 'package:mail_lookup/mail_lookup.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_sync/mail_sync.dart';
import 'package:mail_trust/mail_trust.dart';
import 'package:mail_view/mail_view.dart';

import '../../../app/app.dart' show appName;
import '../../../core/text/mail_text.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/theme/citusmail_theme.dart';
import '../../../core/widgets/avatar.dart';
import '../../../core/widgets/citus_mark.dart';
import '../../../core/widgets/delete_confirm.dart';
import '../../../core/widgets/motion/motion.dart';
import '../../../core/widgets/ui/ui.dart';
import '../../ai/ui/ai_sort_notice.dart';
import '../../ai/ui/ai_translate.dart';
import '../../ai/ui/quick_replies_section.dart';
import '../../compose/state/compose_starter.dart';
import '../../discover/ui/tips.dart';
import '../../inbox/state/mail_controller.dart';
import '../../organise/ui/block_dialog.dart';
import '../../organise/ui/follow_up_sheet.dart';
import '../../organise/ui/follow_ups_list.dart';
import '../../organise/ui/move_dialog.dart';
import '../../organise/ui/snooze_sheet.dart';
import '../../organise/ui/unsubscribe_dialog.dart';
import '../../settings/ui/image_senders_page.dart';
import '../state/summaries.dart';
import 'attachment_save_flow.dart';
import 'attachment_saver.dart';
import 'invitation_card.dart';
import 'link_opener.dart';
import 'read_receipt_line.dart';
import 'rich_document_view.dart';
import 'summary_card.dart';
import 'trust_banner.dart';

/// The right pane: actions, the message header, its body (built lazily,
/// block by block) and attachments, in a column of comfortable reading
/// width, with Reply, Reply all and Forward always in reach at the bottom.
final class ReaderPane extends StatelessWidget {
  const ReaderPane({
    super.key,
    required this.controller,
    this.showBack = false,
    this.toolbarAtBottom = false,
    this.replyBar = true,
  });

  final MailController controller;

  /// On phones the reader covers the list, so it needs a way back.
  final bool showBack;

  /// Phones: the actions are in [ReaderControls] at the bottom of the
  /// screen, within reach of the thumb.
  final bool toolbarAtBottom;

  /// Reply, Reply all and Forward under the message. Off on a phone's
  /// mail screen, where [ReaderControls] has Reply in its one bar.
  final bool replyBar;

  /// Side margins of the pane's bars: they grow a little with the window.
  static double sideMargin(double width, {double least = 20}) =>
      (width * 0.04).clamp(least, 56);

  /// Side margins of the message itself: as [sideMargin], but on a wide
  /// pane they grow so the text stays a readable column
  /// ([CitusmailTheme.readingWidth]) in the middle, instead of lines
  /// running the whole width.
  static double readingMargin(double width) {
    final centred = (width - CitusmailTheme.readingWidth) / 2;
    return centred > sideMargin(width) ? centred : sideMargin(width);
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: controller.reader,
    // Another message: its content eases in.
    builder: (context, reader, _) =>
        ReaderFadeIn(id: reader.message?.id, child: _content(context, reader)),
  );

  Widget _content(BuildContext context, ReaderState reader) {
    final message = reader.message;
    if (message == null) return const _NothingOpen();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!toolbarAtBottom) ...[
          // Again when an AI feature is turned on or off (Summarise).
          ListenableBuilder(
            listenable: controller.services.ai.changes,
            builder: (context, _) => _Toolbar(
              controller: controller,
              reader: reader,
              message: message,
              showBack: showBack,
            ),
          ),
          const Divider(),
        ],
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final side = readingMargin(constraints.maxWidth);
              final padding = EdgeInsets.symmetric(horizontal: side);
              final view = reader is ReaderReady ? reader.view : null;
              final trust = reader is ReaderReady ? reader.trust : null;
              void onLink(Uri link) => LinkOpener.open(
                context,
                link,
                onMailto: controller.composeTo,
                trust: trust,
                safety: controller.services.linkSafety.check,
                offline: controller.offline.value.offline,
                virusTotal: controller.services.virusTotal.enabled
                    ? controller.services.virusTotal.link
                    : null,
              );
              return SelectionArea(
                child: CustomScrollView(
                  key: ValueKey(message.id.value),
                  slivers: [
                    SliverPadding(
                      padding: padding.copyWith(top: 20),
                      sliver: SliverToBoxAdapter(
                        child: _Header(
                          message: message,
                          reader: reader,
                          controller: controller,
                        ),
                      ),
                    ),
                    if (view != null)
                      // Or its translation, as plain text.
                      TranslatedBody(
                        controller: controller,
                        reader: reader,
                        padding: padding,
                        original: SliverPadding(
                          padding: padding,
                          sliver: SliverList.builder(
                            itemCount: view.body.blocks.length,
                            itemBuilder: (_, i) => BlockView(
                              block: view.body.blocks[i],
                              onLink: onLink,
                              images:
                                  reader is ReaderReady &&
                                      reader.imagesShown &&
                                      reader.imagesAllowed
                                  ? controller.services.images.load
                                  : null,
                            ),
                          ),
                        ),
                      ),
                    SliverPadding(
                      padding: padding.copyWith(bottom: 40),
                      sliver: SliverToBoxAdapter(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (view != null &&
                                view.attachments.isNotEmpty) ...[
                              const SizedBox(height: 16),
                              _Attachments(
                                attachments: view.attachments,
                                trust: trust ?? TrustReport.empty,
                                virusTotal:
                                    controller.services.virusTotal.enabled
                                    ? controller.services.virusTotal.file
                                    : null,
                                offline: controller.offline.value.offline,
                              ),
                            ] else if (reader is ReaderReady &&
                                reader.textOnly &&
                                reader.files.isNotEmpty) ...[
                              const SizedBox(height: 16),
                              _FilesNotDownloaded(
                                controller: controller,
                                reader: reader,
                              ),
                            ],
                            if (reader is ReaderReady)
                              QuickReplySection(
                                controller: controller,
                                reader: reader,
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
        if (reader is ReaderReady && replyBar)
          _ReplyBar(controller: controller, reader: reader),
      ],
    );
  }
}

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
        builder: (context, _) => _Toolbar(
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

final class _NothingOpen extends StatelessWidget {
  const _NothingOpen();

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const CitusMark(size: 40),
          const SizedBox(height: 16),
          Text(
            'Select a message to read it',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 6),
          Text(
            'Press ? for keyboard shortcuts',
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: colors.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

/// Subject, sender and notices (blocked images, loading, problems).
final class _Header extends StatelessWidget {
  const _Header({
    required this.message,
    required this.reader,
    required this.controller,
  });

  final StoredMessage message;
  final ReaderState reader;
  final MailController controller;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        MailText.subject(message),
        style: Theme.of(context).textTheme.headlineSmall,
      ),
      const SizedBox(height: 18),
      _Sender(message: message, reader: reader),
      ReadReceiptLine(controller: controller, message: message),
      const SizedBox(height: 20),
      if (controller.blockFor(message) case final block?)
        _BlockedNotice(controller: controller, block: block),
      if (controller.snoozedUntil(message) case final until?)
        _SnoozedNotice(controller: controller, message: message, until: until)
      else if (message.backFromSnooze)
        _Notice(
          icon: AppIcons.snooze,
          text:
              'Back from snooze '
              '(${SnoozeSheet.describe(context, message.listedAt)}).',
        ),
      if (controller.followUpFor(message) case final f?)
        _FollowUpNotice(controller: controller, message: message, followUp: f),
      AiSortNotice(controller: controller, message: message),
      ...switch (reader) {
        ReaderLoading() => [
          const Padding(
            padding: EdgeInsets.all(32),
            child: Center(child: CircularProgressIndicator()),
          ),
        ],
        ReaderFailed(:final reason) => [
          _Notice(icon: AppIcons.offline, text: reason),
          Align(
            alignment: Alignment.centerLeft,
            child: CitusButton(
              variant: CitusButtonVariant.link,
              onPressed: () => controller.open(message),
              child: const Text('Try again'),
            ),
          ),
        ],
        final ReaderReady ready => [
          TrustBanner(report: ready.trust),
          // Only its text is here, and it can't be downloaded whole now.
          if (ready.textOnly && controller.offline.value.offline)
            const _Notice(
              icon: AppIcons.availableOffline,
              text: NeedsConnection.textOnly,
            ),
          // Only while summaries are on, and once asked for (or kept).
          SummaryPanel(controller: controller, message: ready.message),
          // One tip, now and then, when a feature could help here; never
          // under a warning, which is what matters then.
          if (ready.trust.level == TrustLevel.ok)
            if (Tips.forMessage(
                  ready.message,
                  canUnsubscribe:
                      ready.unsubscribe.available && ready.unsubscribed == null,
                  // Not on an invitation: its card is what matters there.
                  firstTimeSender: () =>
                      ready.view.invite == null &&
                      Tips(controller.services.store)
                          .couldTake(Tips.screener, where: ready.message.id) &&
                      controller.isFirstTimeSender(ready.message),
                )
                case final tip?
                when Tips(controller.services.store)
                    .take(tip, where: ready.message.id))
              TipCard(
                key: ValueKey('tip-${ready.message.id.value}'),
                tip: tip,
                controller: controller,
              ),
          if (ready.view.invite case final invite?)
            InvitationCard(
              controller: controller,
              reader: ready,
              invite: invite,
            ),
          if (ready.unsubscribe.available ||
              ready.unsubscribe.reason != null ||
              ready.unsubscribed != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: UnsubscribeStatus(controller: controller, reader: ready),
            ),
          _PrivacyNotice(controller: controller, reader: ready),
          TranslateBar(controller: controller, reader: ready),
          // Asked for a read receipt and none came back yet (those that
          // did show under the header).
          if (controller.receiptsFor(ready.message)?.isEmpty ?? false)
            const _Notice(
              icon: AppIcons.markUnread,
              text:
                  'Read receipt requested. No answer yet: the recipient\'s '
                  'mail app decides whether to send one.',
            ),
          if (ready.view.body.truncated)
            const _Notice(
              icon: AppIcons.truncated,
              text: 'Part of this message was too large or complex to show.',
            ),
        ],
        ReaderEmpty() => const [],
      },
    ],
  );
}

/// The reader's actions. On narrow screens the less frequent ones move into
/// a "More" menu, so every button keeps a comfortable size.
final class _Toolbar extends StatelessWidget {
  const _Toolbar({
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
    // Grouped by what they do: where it goes, how it's marked, the sender.
    // Replying is in the bar under the message.
    final everyday = <_Action>[
      if (controller.isInJunk(message))
        _Action(
          'Not spam',
          AppIcons.notSpam,
          () => controller.notSpam([message]),
        ),
      if (archive != null && archive.id != message.mailboxId)
        _Action(
          'Archive (E)',
          AppIcons.archive,
          () => controller.archive([message]),
        ),
      if (controller.snoozedUntil(message) != null) ...[
        _Action(
          'Change snooze time (B)',
          AppIcons.snooze,
          () => SnoozeSheet.show(context, controller, [message]),
        ),
        _Action(
          'Unsnooze',
          AppIcons.unsnooze,
          () => controller.unsnooze([message]),
        ),
      ] else if (controller.canSnooze(message))
        _Action(
          'Snooze (B)',
          AppIcons.snooze,
          () => SnoozeSheet.show(context, controller, [message]),
        ),
      if (controller.canFollowUp(message))
        _Action(
          controller.followUpFor(message) == null
              ? 'Remind me if no reply'
              : 'Change reminder',
          AppIcons.remind,
          () => FollowUpSheet.show(context, controller, message),
        ),
      _Action(
        inTrash ? 'Delete forever' : 'Move to Trash (#)',
        inTrash ? AppIcons.deleteForever : AppIcons.delete,
        () => _delete(context, inTrash),
      ),
      _Action(
        'Move to folder (V)',
        AppIcons.move,
        () => MoveDialog.show(context, controller, [message]),
      ),
      _Action(
        message.flags.flagged ? 'Unpin (S)' : 'Pin (S)',
        message.flags.flagged ? AppIcons.pinOn : AppIcons.pinOff,
        () => controller.togglePin([message]),
        color: message.flags.flagged ? MailText.pinColor : null,
        group: 1,
      ),
      _Action(
        message.flags.seen ? 'Mark as unread (U)' : 'Mark as read (U)',
        message.flags.seen ? AppIcons.markUnread : AppIcons.markRead,
        () => controller.toggleRead([message]),
        group: 1,
      ),
      if (controller.blockFor(message) case final block?)
        _Action(
          'Unblock sender',
          AppIcons.unblock,
          () => controller.unblock(block),
          group: 2,
        )
      else if (controller.canBlock(message))
        _Action(
          'Block sender',
          AppIcons.block,
          () => BlockDialog.show(context, controller, message),
          group: 2,
        ),
      // The AI assistant, when the user turned summaries on.
      if (reader is ReaderReady && controller.services.summaries.available)
        ..._summaryActions(),
      if (reader is ReaderReady && AiTranslate.isOn(controller))
        _Action(
          'Translate',
          AppIcons.translate,
          () => AiTranslate.run(context, controller, reader as ReaderReady),
          group: 3,
        ),
      // The whole message, as the server sent it.
      if (reader is ReaderReady) ...[
        _Action(
          'Forward as attachment',
          AppIcons.forwardAsAttachment,
          () => controller.forwardAsAttachment(reader as ReaderReady),
          group: 3,
          rare: true,
        ),
        _Action(
          'Save as .eml',
          AppIcons.save,
          () => _saveEml(context),
          group: 3,
          rare: true,
        ),
        _Action(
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
        final room = constraints.maxWidth - 16 - 48 - (replying ? 132 : 0);
        final all =
            !replying && rare.isEmpty && fitting(room) == actions.length;
        final shown = all
            ? actions
            : actions
                  .take(fitting(room - 48).clamp(1, actions.length))
                  .toList();
        final more = [
          if (replying) ...[
            _Action(
              'Reply all (A)',
              AppIcons.replyAll,
              () => controller.replyAll(ready),
            ),
            _Action(
              'Forward (F)',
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
                  tooltip: 'Reply (R)',
                  variant: CitusButtonVariant.secondary,
                  icon: AppIcons.reply,
                  onPressed: () => controller.reply(ready),
                  child: const Text('Reply'),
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
  List<_Action> _summaryActions() {
    final summaries = controller.services.summaries;
    final emails = summaries.conversationOf(message).length;
    return [
      _Action(
        'Summarise',
        AppIcons.summarise,
        () => summaries.ask(message, SummaryScope.message),
        group: 3,
      ),
      if (emails > 1)
        _Action(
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
      messenger.showSnackBar(SnackBar(content: Text('Saved to ${file.path}')));
    } on Object {
      messenger.showSnackBar(
        const SnackBar(content: Text('Couldn\'t save the message.')),
      );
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
      builder: (context) => _OriginalDialog(
        text: text,
        cut: raw.length > shown,
        onSave: () => _saveEml(context),
      ),
    );
  }

  /// Only the text of the message is on the device ("Available
  /// offline"): what needs the whole one says so.
  void _needsWholeMessage(ScaffoldMessengerState messenger) {
    if (!controller.services.store.messages.isTextOnly(message.id)) return;
    messenger.showSnackBar(
      const SnackBar(content: Text(ComposeStarter.needsWholeMessage)),
    );
  }

  Future<void> _delete(BuildContext context, bool forever) async {
    if (forever && !await confirmDeleteForever(context)) return;
    controller.delete([message]);
  }
}

/// "Show original": the raw message in a scrollable, selectable view.
final class _OriginalDialog extends StatelessWidget {
  const _OriginalDialog({
    required this.text,
    required this.cut,
    required this.onSave,
  });

  final String text;

  /// Only the start is shown (very large message).
  final bool cut;
  final VoidCallback onSave;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final split = text.indexOf(RegExp(r'\r?\n\r?\n'));
    final headers = split < 0 ? text : text.substring(0, split);
    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 900, maxHeight: 760),
        child: DefaultTabController(
          length: 2,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 8, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Original message',
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                    CitusButton.icon(
                      tooltip: 'Copy',
                      icon: AppIcons.copy,
                      onPressed: () async {
                        final messenger = ScaffoldMessenger.maybeOf(context);
                        await Clipboard.setData(ClipboardData(text: text));
                        messenger?.showSnackBar(
                          const SnackBar(content: Text('Copied')),
                        );
                      },
                    ),
                    CitusButton.icon(
                      tooltip: 'Save as .eml',
                      icon: AppIcons.save,
                      onPressed: onSave,
                    ),
                    CitusButton.icon(
                      tooltip: 'Close',
                      icon: AppIcons.close,
                      onPressed: () => Navigator.pop(context),
                    ),
                  ],
                ),
              ),
              // Under the title, not spread across the wide dialog: 4 plus
              // the tab's own 16 lines the first label up with it.
              const TabBar(
                isScrollable: true,
                tabAlignment: TabAlignment.start,
                padding: EdgeInsets.symmetric(horizontal: CitusSpace.xs),
                tabs: [
                  Tab(text: 'Headers'),
                  Tab(text: 'Source'),
                ],
              ),
              Expanded(
                child: TabBarView(
                  children: [
                    for (final body in [headers, text])
                      SingleChildScrollView(
                        padding: const EdgeInsets.all(16),
                        child: SelectableText(
                          body + (cut && body == text ? '\n[…]' : ''),
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 12.5,
                            height: 1.4,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

final class _Action {
  const _Action(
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

final class _Sender extends StatelessWidget {
  const _Sender({required this.message, required this.reader});

  final StoredMessage message;
  final ReaderState reader;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final from = message.from;
    final muted = theme.colorScheme.onSurfaceVariant;
    final (to, cc) = switch (reader) {
      ReaderReady(:final to, :final cc) => (to, cc),
      _ => (const <MailAddress>[], const <MailAddress>[]),
    };
    final date = Text(
      MailText.fullDate(context, message.sentAt ?? message.receivedAt),
      style: theme.textTheme.bodySmall?.copyWith(color: muted),
    );
    // Phones: the date gets its own line instead of wrapping beside the name.
    final narrow = MediaQuery.sizeOf(context).width < 520;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Avatar(name: MailText.sender(message), address: from?.address ?? ''),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    flex: 3,
                    child: Text(
                      MailText.sender(message),
                      style: theme.textTheme.titleSmall,
                    ),
                  ),
                  if (!narrow) ...[
                    const SizedBox(width: 8),
                    Flexible(
                      flex: 2,
                      child: DefaultTextStyle.merge(
                        textAlign: TextAlign.end,
                        child: date,
                      ),
                    ),
                  ],
                ],
              ),
              if (from != null)
                Text(
                  from.address,
                  style: theme.textTheme.bodySmall?.copyWith(color: muted),
                ),
              if (narrow) date,
              if (to.isNotEmpty)
                Text(
                  'To: ${to.map(MailText.address).join(', ')}',
                  style: theme.textTheme.bodySmall?.copyWith(color: muted),
                ),
              if (cc.isNotEmpty)
                Text(
                  'Cc: ${cc.map(MailText.address).join(', ')}',
                  style: theme.textTheme.bodySmall?.copyWith(color: muted),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// What the app kept from the sender: trackers, hidden images (with the
/// choice to load them), and an ignored read-receipt request.
final class _PrivacyNotice extends StatelessWidget {
  const _PrivacyNotice({required this.controller, required this.reader});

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
final class _BlockedNotice extends StatelessWidget {
  const _BlockedNotice({required this.controller, required this.block});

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
final class _SnoozedNotice extends StatelessWidget {
  const _SnoozedNotice({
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
final class _FollowUpNotice extends StatelessWidget {
  const _FollowUpNotice({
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

final class _Notice extends StatelessWidget {
  const _Notice({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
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
            child: Text(text, style: TextStyle(color: colors.onSurfaceVariant)),
          ),
        ],
      ),
    );
  }
}

/// The files of an email whose text alone is on the device ("Available
/// offline"), listed from the server's structure: a tap downloads the
/// whole email (online; then they show as usual, checked), or says it
/// needs a connection.
final class _FilesNotDownloaded extends StatelessWidget {
  const _FilesNotDownloaded({required this.controller, required this.reader});

  final MailController controller;
  final ReaderReady reader;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final file in reader.files)
        if (!file.isLayoutImage)
          _chip(context, file, reader.trust.attachment(file.name)),
    ],
  );

  /// A file, marked as the checks judged its name.
  Widget _chip(BuildContext context, FilePart file, AttachmentVerdict? risky) {
    final style = risky == null ? null : TrustStyle.of(context, risky.level);
    return CitusChip(
      icon: style?.icon ?? AppIcons.attachment,
      background: style?.background,
      foreground: style?.foreground,
      label: Text('${file.name} · ${MailText.size(file.size)}'),
      tooltip: controller.offline.value.offline
          ? NeedsConnection.attachment
          : risky?.reason ?? 'Download',
      onPressed: () => _download(context),
    );
  }

  Future<void> _download(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    void needsConnection() => messenger.showSnackBar(
      const SnackBar(content: Text(NeedsConnection.attachment)),
    );
    if (controller.offline.value.offline) return needsConnection();
    try {
      await controller.readerController.downloadWhole(reader);
    } on Object {
      needsConnection();
    }
  }
}

final class _Attachments extends StatelessWidget {
  const _Attachments({
    required this.attachments,
    required this.trust,
    this.virusTotal,
    this.offline = false,
  });

  final List<AttachmentView> attachments;
  final TrustReport trust;

  /// No account can connect (VirusTotal needs one).
  final bool offline;

  /// VirusTotal by file hash, when the user turned it on.
  final Future<VirusTotalReport> Function(List<int> bytes)? virusTotal;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final attachment in attachments)
        _chip(context, attachment, trust.attachment(attachment.fileName)),
    ],
  );

  Widget _chip(
    BuildContext context,
    AttachmentView attachment,
    AttachmentVerdict? verdict,
  ) {
    final style = verdict == null
        ? null
        : TrustStyle.of(context, verdict.level);
    return CitusChip(
      icon: style?.icon ?? AppIcons.attachment,
      background: style?.background,
      foreground: style?.foreground,
      label: Text(
        '${attachment.displayName} · ${MailText.size(attachment.approximateSize)}',
      ),
      tooltip: verdict == null ? 'Save to Downloads' : verdict.reason,
      onPressed: () => _save(context, attachment, verdict),
    );
  }

  Future<void> _save(
    BuildContext context,
    AttachmentView attachment,
    AttachmentVerdict? verdict,
  ) => AttachmentSaveFlow.save(
    context,
    fileName: attachment.fileName,
    bytes: attachment.bytes,
    verdict: verdict,
    virusTotal: virusTotal,
    offline: offline,
  );
}

/// Reply, Reply all and Forward, pinned under the message so they are
/// always in reach, lined up with the reading column.
final class _ReplyBar extends StatelessWidget {
  const _ReplyBar({required this.controller, required this.reader});

  final MailController controller;
  final ReaderReady reader;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(top: BorderSide(color: colors.outlineVariant)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final side = ReaderPane.sideMargin(constraints.maxWidth, least: 16);
          final narrow = constraints.maxWidth < 420;
          Widget button(
            String label,
            String tooltip,
            IconData icon,
            VoidCallback onPressed, {
            bool main = false,
          }) {
            // Phones: the three share the width, without icons to fit.
            final Widget child = CitusButton(
              variant: main
                  ? CitusButtonVariant.secondary
                  : CitusButtonVariant.outline,
              size: narrow ? CitusSize.sm : CitusSize.md,
              icon: narrow ? null : icon,
              expand: narrow,
              tooltip: tooltip,
              onPressed: onPressed,
              child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
            );
            return narrow ? Expanded(child: child) : child;
          }

          final buttons = [
            button(
              'Reply',
              'Reply (R)',
              AppIcons.reply,
              () => controller.reply(reader),
              main: true,
            ),
            button(
              'Reply all',
              'Reply all (A)',
              AppIcons.replyAll,
              () => controller.replyAll(reader),
            ),
            button(
              'Forward',
              'Forward (F)',
              AppIcons.forward,
              () => controller.forward(reader),
            ),
          ];
          return Padding(
            padding: EdgeInsets.fromLTRB(side, 10, side, 10),
            child: Row(
              children: [
                for (final (i, b) in buttons.indexed) ...[
                  if (i > 0) const SizedBox(width: 8),
                  b,
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}
