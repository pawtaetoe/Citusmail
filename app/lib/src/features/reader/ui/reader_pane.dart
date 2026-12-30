// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_trust/mail_trust.dart';
import 'package:mail_view/mail_view.dart';

import '../../../core/text/mail_text.dart';
import '../../../core/text/text_direction.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/theme/citusmail_theme.dart';
import '../../../core/widgets/avatar.dart';
import '../../../core/widgets/citus_mark.dart';
import '../../../core/widgets/flap.dart';
import '../../../core/widgets/motion/motion.dart';
import '../../../core/widgets/skeleton_rows.dart';
import '../../../core/widgets/ui/ui.dart';
import '../../accounts/state/sign_in_fix.dart';
import '../../ai/ui/ai_sort_notice.dart';
import '../../ai/ui/ai_translate.dart';
import '../../ai/ui/quick_replies_section.dart';
import '../../discover/ui/tips.dart';
import '../../inbox/state/mail_controller.dart';
import '../../organise/ui/snooze_sheet.dart';
import '../../organise/ui/unsubscribe_dialog.dart';
import 'attachment_save_flow.dart';
import 'attachments_strip.dart';
import 'files_not_downloaded.dart';
import 'invitation_card.dart';
import 'open_mail_link.dart';
import 'provenance_panel.dart';
import 'quoted_text.dart';
import 'read_receipt_line.dart';
import 'reader_notices.dart';
import 'reader_toolbar.dart';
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

  /// Saves [attachment] of the open email to Downloads, asking first if
  /// the checks found its name risky. [context] is the pane's, which
  /// outlives the attachment chips.
  Future<void> _save(BuildContext context, AttachmentView attachment) {
    final reader = controller.reader.value;
    final trust = reader is ReaderReady ? reader.trust : TrustReport.empty;
    return AttachmentSaveFlow.save(
      context,
      fileName: attachment.fileName,
      bytes: attachment.bytes,
      verdict: trust.attachment(attachment.fileName),
      virusTotal: controller.services.virusTotal.enabled
          ? controller.services.virusTotal.file
          : null,
      offline: controller.offline.value.offline,
    );
  }

  /// The files of an email whose text alone is here: a tap downloads the
  /// email and saves that file, all from the one tap.
  Widget _filesNotDownloaded(BuildContext context, ReaderReady reader) {
    final id = reader.message.id;
    return FilesNotDownloaded(
      key: ValueKey('files-${id.value}'),
      files: reader.files,
      trust: reader.trust,
      offline: () => controller.offline.value.offline,
      usesOAuth: () =>
          controller.services.store.accounts
              .byId(reader.message.accountId)
              ?.usesOAuth ??
          false,
      download: () async {
        await controller.readerController.downloadWhole(reader);
        return switch (controller.reader.value) {
          ReaderReady(:final message, :final view, textOnly: false)
              when message.id == id =>
            view,
          _ => null,
        };
      },
      onDownloaded: (attachment) {
        if (context.mounted) _save(context, attachment);
      },
    );
  }

  Widget _content(BuildContext context, ReaderState reader) {
    final message = reader.message;
    if (message == null) {
      return _NothingOpen(
        keyHint: controller.services.settings.singleKeyShortcuts,
      );
    }
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    // Phones: a shallower flap.
    final narrow = MediaQuery.sizeOf(context).width < 520;
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!toolbarAtBottom) ...[
          // Again when an AI feature is turned on or off (Summarise).
          ListenableBuilder(
            listenable: controller.services.ai.changes,
            builder: (context, _) => ReaderToolbar(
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
              final isReply =
                  message.inReplyTo != null || message.references.isNotEmpty;
              final quote = isReply ? view?.body.repeatedQuote : null;
              void onLink(Uri link) =>
                  openMailLink(context, controller, link, trust: trust);
              final letter = SelectionArea(
                child: CustomScrollView(
                  key: ValueKey(message.id.value),
                  slivers: [
                    SliverToBoxAdapter(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          ColoredBox(
                            color: colors.envelope,
                            child: Padding(
                              padding: padding.copyWith(top: 20, bottom: 14),
                              child: _Envelope(
                                message: message,
                                reader: reader,
                                controller: controller,
                              ),
                            ),
                          ),
                          Flap(
                            color: colors.envelope,
                            depth: narrow ? 22 : 28,
                            line: colors.flapLine,
                          ),
                        ],
                      ),
                    ),
                    SliverPadding(
                      padding: padding.copyWith(top: 8),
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
                            itemBuilder: (_, i) {
                              final block = view.body.blocks[i];
                              final drawn = BlockView(
                                block: block,
                                onLink: onLink,
                                images:
                                    reader is ReaderReady &&
                                        reader.imagesShown &&
                                        reader.imagesAllowed
                                    ? controller.services.images.load
                                    : null,
                              );
                              return identical(block, quote)
                                  ? QuotedText(child: drawn)
                                  : drawn;
                            },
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
                              AttachmentsStrip(
                                attachments: view.attachments,
                                trust: trust ?? TrustReport.empty,
                                onSave: (a) => _save(context, a),
                              ),
                            ] else if (reader is ReaderReady &&
                                reader.textOnly &&
                                reader.files.isNotEmpty) ...[
                              const SizedBox(height: 16),
                              _filesNotDownloaded(context, reader),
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
              return ColoredBox(color: colors.letter, child: letter);
            },
          ),
        ),
        if (reader is ReaderReady && replyBar)
          _ReplyBar(controller: controller, reader: reader),
      ],
    );
    if (!toolbarAtBottom) return body;
    // Phones: the envelope runs up behind the status bar.
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: statusBarOn(theme.brightness),
      child: ColoredBox(
        color: colors.envelope,
        child: SafeArea(bottom: false, left: false, right: false, child: body),
      ),
    );
  }
}

final class _NothingOpen extends StatelessWidget {
  const _NothingOpen({required this.keyHint});

  /// Whether `?` works, and so is mentioned.
  final bool keyHint;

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
          if (keyHint) ...[
            const SizedBox(height: 6),
            Text(
              'Press ? for keyboard shortcuts',
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: colors.onSurfaceVariant),
            ),
          ],
        ],
      ),
    );
  }
}

/// Subject and sender, on the envelope.
final class _Envelope extends StatelessWidget {
  const _Envelope({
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
        textDirection: textDirectionOf(MailText.subject(message)),
      ),
      const SizedBox(height: 12),
      _Sender(
        message: message,
        reader: reader,
        account: controller.accounts.length < 2
            ? null
            : controller.accounts
                  .where((a) => a.id == message.accountId)
                  .firstOrNull
                  ?.email,
      ),
    ],
  );
}

/// Notices about the message (blocked images, loading, problems).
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
      ReadReceiptLine(controller: controller, message: message),
      const SizedBox(height: 8),
      if (controller.blockFor(message) case final block?)
        BlockedNotice(controller: controller, block: block),
      if (controller.snoozedUntil(message) case final until?)
        SnoozedNotice(controller: controller, message: message, until: until)
      else if (message.backFromSnooze)
        ReaderNotice(
          icon: AppIcons.snooze,
          text:
              'Back from snooze '
              '(${SnoozeSheet.describe(context, message.listedAt)}).',
        ),
      if (controller.followUpFor(message) case final f?)
        FollowUpNotice(controller: controller, message: message, followUp: f),
      AiSortNotice(controller: controller, message: message),
      ...switch (reader) {
        ReaderLoading() => [
          _provenance(),
          const SizedBox(
            height: 200,
            child: SkeletonRows(
              count: 3,
              avatar: false,
              label: 'Opening the message…',
              padding: EdgeInsets.zero,
            ),
          ),
        ],
        ReaderFailed(:final reason, :final refused) => [
          _provenance(),
          ReaderNotice(
            icon: refused == null ? AppIcons.offline : AppIcons.problem,
            text: reason,
          ),
          Wrap(
            spacing: CitusSpace.s,
            children: [
              if ((refused, controller.onReconnect) case (
                final account?,
                final reconnect?,
              ))
                CitusButton(
                  variant: CitusButtonVariant.link,
                  onPressed: () => reconnect(account),
                  child: Text(signInFixLabel(oauth: account.usesOAuth)),
                ),
              CitusButton(
                variant: CitusButtonVariant.link,
                onPressed: () => controller.open(message),
                child: const Text('Try again'),
              ),
            ],
          ),
        ],
        final ReaderReady ready => [
          TrustBanner(
            report: ready.trust,
            onMoveToSpam: controller.canReportSpam(message)
                ? () => controller.reportSpam([message])
                : null,
          ),
          _provenance(ready),
          NewerMessagesLine(controller: controller, message: message),
          // Only its text is here, and it can't be downloaded whole now.
          if (ready.textOnly && controller.offline.value.offline)
            const ReaderNotice(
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
                      controller.couldTakeTip(
                        Tips.screener.id,
                        where: ready.message.id,
                      ) &&
                      controller.isFirstTimeSender(ready.message),
                )
                case final tip?
                when controller.takeTip(tip.id, where: ready.message.id))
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
          TranslateBar(controller: controller, reader: ready),
          // Asked for a read receipt and none came back yet (those that
          // did show under the header).
          if (controller.receiptsFor(ready.message)?.isEmpty ?? false)
            const ReaderNotice(
              icon: AppIcons.markUnread,
              text:
                  'Read receipt requested. No answer yet: the recipient\'s '
                  'mail app decides whether to send one.',
            ),
          if (ready.view.body.truncated)
            const ReaderNotice(
              icon: AppIcons.truncated,
              text: 'Part of this message was too large or complex to show.',
            ),
        ],
        ReaderEmpty() => const [],
      },
    ],
  );

  // Keyed, so loading keeps the same panel.
  Widget _provenance([ReaderReady? ready]) => ProvenancePanel(
    key: ValueKey('from-${message.id.value}'),
    controller: controller,
    message: message,
    reader: ready,
  );
}

final class _Sender extends StatelessWidget {
  const _Sender({
    required this.message,
    required this.reader,
    required this.account,
  });

  final StoredMessage message;
  final ReaderState reader;

  /// The address of the account it is in; null with one account only.
  final String? account;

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
      style: CitusmailTheme.condensed(
        theme.textTheme.bodySmall?.copyWith(color: muted),
      ),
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
              if (account case final account?)
                Text(
                  'Account: $account',
                  style: theme.textTheme.bodySmall?.copyWith(color: muted),
                ),
            ],
          ),
        ),
      ],
    );
  }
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
          const gap = 8.0;
          // Phones: at least a third each; a longer label wraps the row.
          final share = narrow
              ? (constraints.maxWidth - side * 2 - gap * 2) / 3
              : 0.0;
          Widget button(
            String label,
            String tooltip,
            IconData icon,
            VoidCallback onPressed, {
            bool main = false,
          }) {
            // Phones: the three share the width, without icons to fit.
            return ConstrainedBox(
              constraints: BoxConstraints(minWidth: share),
              child: CitusButton(
                variant: main
                    ? CitusButtonVariant.secondary
                    : CitusButtonVariant.outline,
                size: narrow ? CitusSize.sm : CitusSize.md,
                icon: narrow ? null : icon,
                tooltip: tooltip,
                onPressed: onPressed,
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            );
          }

          final withKey = controller.services.settings.withKey;
          final buttons = [
            button(
              'Reply',
              withKey('Reply', 'R'),
              AppIcons.reply,
              () => controller.reply(reader),
              main: true,
            ),
            button(
              'Reply all',
              withKey('Reply all', 'A'),
              AppIcons.replyAll,
              () => controller.replyAll(reader),
            ),
            button(
              'Forward',
              withKey('Forward', 'F'),
              AppIcons.forward,
              () => controller.forward(reader),
            ),
          ];
          return Padding(
            padding: EdgeInsets.fromLTRB(side, 10, side, 10),
            // Full width, so buttons that all fit still start at the column.
            child: SizedBox(
              width: double.infinity,
              child: Wrap(spacing: gap, runSpacing: gap, children: buttons),
            ),
          );
        },
      ),
    );
  }
}
