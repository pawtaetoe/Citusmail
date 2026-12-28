// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:mail_store/mail_store.dart';

import '../../../core/text/mail_text.dart';
import '../../../core/text/numbers.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/theme/citusmail_theme.dart';
import '../../../core/widgets/ui/ui.dart';
import '../state/mail_controller.dart';
import '../state/mail_location.dart';
import '../state/message_list_model.dart';
import 'inbox_heading.dart';

/// Under the Inbox's Pinned section: how many more are pinned in other
/// folders, and a way to see them all (the Pins list).
final class PinsElsewhere extends StatelessWidget {
  const PinsElsewhere({
    super.key,
    required this.controller,
    required this.here,
  });

  final MailController controller;

  /// Pinned mail in this Inbox's section.
  final int here;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: controller.counts,
    builder: (context, counts, _) {
      final elsewhere = counts.pins - here;
      if (elsewhere <= 0) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.fromLTRB(58, 0, 16, 8),
        child: Align(
          alignment: Alignment.centerLeft,
          child: CitusButton(
            key: const ValueKey('see-all-pins'),
            variant: CitusButtonVariant.link,
            icon: AppIcons.pins,
            onPressed: () => controller.goTo(const PinsLocation()),
            child: Text(
              elsewhere == 1
                  ? '1 more pinned elsewhere · See all pins'
                  : '$elsewhere more pinned elsewhere · See all pins',
            ),
          ),
        ),
      );
    },
  );
}

/// A section's pinned accordion header. The whole of it folds and unfolds.
///
/// "Mark all as read" is a button only while the section is open and its
/// mail in sight; folded, it is in the header's menu (press and hold,
/// right-click or the menu key), and a screen reader action.
final class SectionHeader extends StatelessWidget {
  const SectionHeader(this.state, this.controller, {super.key});

  final SectionState state;
  final MailController controller;

  @override
  Widget build(BuildContext context) =>
      PinnedHeading(child: _SectionHeaderRow(state, controller));
}

final class _SectionHeaderRow extends StatefulWidget {
  const _SectionHeaderRow(this.state, this.controller);

  final SectionState state;
  final MailController controller;

  @override
  State<_SectionHeaderRow> createState() => _SectionHeaderRowState();
}

final class _SectionHeaderRowState extends State<_SectionHeaderRow> {
  final _menu = MenuController();

  static const _markAllAction = CustomSemanticsAction(
    label: 'Mark all as read',
  );

  void _markAllRead() =>
      widget.controller.markSectionRead(widget.state.section);

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final state = widget.state;
    final section = state.section;
    final total = state.count.total;
    final unread = state.count.unread;
    final name = MailText.section(section);
    final senders = {
      for (final m in state.messages.take(MessageListModel.collapsedPreview))
        MailText.sender(m),
    }.join(', ');
    // Folded sections say who wrote (or how many), so they can stay
    // folded; an open section shows its messages, so it says nothing.
    final summary = state.expanded
        ? null
        : senders.isEmpty
        ? countOf(total, 'message')
        : senders;
    final openMenu = unread > 0 ? _menu.open : null;
    final header = CallbackShortcuts(
      bindings: {
        if (openMenu != null) ...{
          const SingleActivator(LogicalKeyboardKey.contextMenu): openMenu,
          const SingleActivator(LogicalKeyboardKey.f10, shift: true): openMenu,
        },
      },
      child: InkWell(
        onTap: () => widget.controller.list.toggleSection(section),
        onLongPress: openMenu,
        onSecondaryTapUp: openMenu == null
            ? null
            : (d) => _menu.open(position: d.localPosition),
        child: CitusEdgeRing(
          child: InboxHeading(
            icon: MailText.sectionIcon(section),
            iconColor: MailText.sectionColor(section, colors),
            name: name,
            quiet: true,
            unread: unread,
            summary: summary,
            controls: [
              // Its own node, so the fold button doesn't announce it.
              if (state.expanded && unread > 0)
                Semantics(
                  container: true,
                  child: CitusButton.icon(
                    tooltip: 'Mark all $name as read',
                    icon: AppIcons.markAllRead,
                    onPressed: _markAllRead,
                  ),
                ),
              AnimatedRotation(
                turns: state.expanded ? 0.5 : 0,
                duration: CitusMotion.of(context, CitusMotion.fold),
                curve: CitusMotion.standard,
                child: Icon(AppIcons.expand, color: colors.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ),
    );
    return CitusMenu(
      controller: _menu,
      items: [
        CitusMenuItem(
          icon: AppIcons.markAllRead,
          onSelected: _markAllRead,
          child: Text(
            unread == 1
                ? 'Mark 1 email as read'
                : 'Mark all ${grouped(unread)} as read',
          ),
        ),
      ],
      builder: (context, _) => Semantics(
        button: true,
        expanded: state.expanded,
        label: [
          '$name, $total messages, $unread unread',
          if (!state.expanded && senders.isNotEmpty) senders,
        ].join('. '),
        customSemanticsActions: {if (unread > 0) _markAllAction: _markAllRead},
        child: header,
      ),
    );
  }
}

/// The Screener at the top of the Smart Inbox: how many first-time
/// senders wait for a decision. Shaped like a section header.
final class ScreenerEntry extends StatelessWidget {
  const ScreenerEntry({super.key, required this.waiting, required this.onOpen});

  final int waiting;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final who = waiting == 1
        ? '1 new sender is waiting'
        : '$waiting new senders are waiting';
    return Material(
      color: ListColors.of(context).background,
      child: Semantics(
        button: true,
        label: 'Screener, $who',
        child: InkWell(
          onTap: onOpen,
          child: CitusEdgeRing(
            child: InboxHeading(
              icon: MailText.sectionIcon(SmartSection.screener),
              iconColor: MailText.sectionColor(SmartSection.screener, colors),
              name: 'Screener',
              quiet: true,
              summary: '$who for your OK',
              controls: [
                Icon(AppIcons.chevron, color: colors.onSurfaceVariant),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
