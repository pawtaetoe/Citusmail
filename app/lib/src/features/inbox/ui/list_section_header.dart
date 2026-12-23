// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';
import 'package:mail_store/mail_store.dart';

import '../../../core/text/mail_text.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/theme/citusmail_theme.dart';
import '../../../core/widgets/motion/motion.dart';
import '../../../core/widgets/ui/ui.dart';
import '../state/mail_controller.dart';
import '../state/mail_location.dart';
import '../state/message_list_model.dart';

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

/// An accordion header that stays at the top while its section scrolls:
/// name, unread count, the senders of a collapsed section, "mark all read".
final class SectionHeader extends SliverPersistentHeaderDelegate {
  SectionHeader(this.state, this.controller, this.textScaler);

  final SectionState state;
  final MailController controller;

  /// Larger text makes the header taller, so its two lines still fit.
  final TextScaler textScaler;

  static const height = 52.0;

  double get _height => height + textScaler.scale(36) - 36;

  @override
  double get minExtent => _height;
  @override
  double get maxExtent => _height;

  @override
  bool shouldRebuild(SectionHeader old) => true;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final section = state.section;
    final count = state.count;
    final senders = {
      for (final m in state.messages.take(MessageListModel.collapsedPreview))
        MailText.sender(m),
    }.join(', ');
    final total = count.total == 1 ? '1 message' : '${count.total} messages';
    // Folded sections say who wrote (or how many), so they can stay
    // folded; an open section shows its messages, so it says nothing.
    final summary = state.expanded
        ? null
        : senders.isEmpty
        ? total
        : senders;
    return Material(
      color: ListColors.of(context).background,
      child: Semantics(
        button: true,
        expanded: state.expanded,
        label:
            '${MailText.section(section)}, ${count.total} messages, ${count.unread} unread',
        child: InkWell(
          onTap: () => controller.list.toggleSection(section),
          child: DecoratedBox(
            // A rule only while the header floats over its messages.
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: overlapsContent
                      ? colors.outlineVariant
                      : Colors.transparent,
                ),
              ),
            ),
            child: Padding(
              // The icon sits over the avatars, the name over the senders.
              // 2 above and below: "mark all read" gets its full 48.
              padding: const EdgeInsets.fromLTRB(22, 2, 6, 2),
              child: Row(
                children: [
                  SizedBox(
                    width: 36,
                    child: Icon(
                      MailText.sectionIcon(section),
                      size: 18,
                      color: MailText.sectionColor(section, colors),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                MailText.section(section),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleSmall,
                              ),
                            ),
                            if (count.unread > 0) ...[
                              const SizedBox(width: 10),
                              CountSwitcher(
                                count: count.unread,
                                builder: (context, unread) => Text(
                                  '$unread new',
                                  style: theme.textTheme.labelMedium?.copyWith(
                                    color: colors.primary,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        if (summary != null)
                          Text(
                            summary,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                              height: 1.3,
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (count.unread > 0)
                    CitusButton.icon(
                      tooltip: 'Mark all ${MailText.section(section)} as read',
                      icon: AppIcons.markAllRead,
                      onPressed: () => controller.markSectionRead(section),
                    ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: AnimatedRotation(
                      turns: state.expanded ? 0.5 : 0,
                      duration: CitusMotion.of(context, CitusMotion.fold),
                      curve: CitusMotion.standard,
                      child: Icon(
                        AppIcons.expand,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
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
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final who = waiting == 1
        ? '1 new sender is waiting'
        : '$waiting new senders are waiting';
    return Material(
      color: ListColors.of(context).background,
      child: Semantics(
        button: true,
        label: 'Screener, $who',
        excludeSemantics: true,
        child: InkWell(
          onTap: onOpen,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 8, 6, 8),
            child: Row(
              children: [
                SizedBox(
                  width: 36,
                  child: Icon(
                    MailText.sectionIcon(SmartSection.screener),
                    size: 18,
                    color: MailText.sectionColor(SmartSection.screener, colors),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text('Screener', style: theme.textTheme.titleSmall),
                          const SizedBox(width: 10),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: colors.primaryContainer,
                              borderRadius: BorderRadius.circular(
                                CitusTokens.radiusControl,
                              ),
                            ),
                            child: Text(
                              '$waiting',
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: colors.onPrimaryContainer,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                      Text(
                        '$who for your OK',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                          height: 1.3,
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Icon(AppIcons.chevron, color: colors.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
