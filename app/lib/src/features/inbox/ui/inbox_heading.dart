// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/text/numbers.dart';
import '../../../core/theme/citusmail_theme.dart';
import '../../../core/widgets/motion/motion.dart';
import '../../../core/widgets/text_size.dart';

/// Keeps a heading at the top while its messages scroll, with a rule only
/// while it floats over them.
final class PinnedHeading extends StatelessWidget {
  const PinnedHeading({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final rule = Theme.of(context).colorScheme.outlineVariant;
    return SliverLayoutBuilder(
      builder: (context, sliver) => PinnedHeaderSliver(
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: sliver.scrollOffset > 0 ? rule : Colors.transparent,
              ),
            ),
          ),
          child: Material(
            color: ListColors.of(context).background,
            child: child,
          ),
        ),
      ),
    );
  }
}

/// What every heading of the Smart Inbox looks like, so they are evenly
/// spaced: the icon over the avatars, the name (and an unread count)
/// over the senders, the controls over the dates. As tall as its content.
///
/// Its words are not read out: whoever shows it says them in one label.
final class InboxHeading extends StatelessWidget {
  const InboxHeading({
    super.key,
    required this.icon,
    required this.iconColor,
    required this.name,
    this.quiet = false,
    this.unread = 0,
    this.summary,
    this.summaryLines = 1,
    this.controls = const [],
  });

  final IconData icon;
  final Color iconColor;
  final String name;

  /// Lighter than unread mail: it leads to mail, it is not news itself.
  final bool quiet;
  final int unread;

  /// The muted line under the name.
  final String? summary;
  final int summaryLines;

  /// At the end, each in a slot as wide as a touch target.
  final List<Widget> controls;

  static const _minHeight = 52.0;
  static const _iconWidth = 36.0;
  static const _iconGap = 12.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final nameStyle = theme.textTheme.titleSmall?.copyWith(
      fontWeight: quiet ? FontWeight.w500 : null,
    );
    final countStyle = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.primary,
      fontWeight: FontWeight.w600,
    );
    final titles = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // The count moves under the name when both don't fit.
        Wrap(
          spacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(name, style: nameStyle),
            if (unread > 0)
              CountSwitcher(
                // One mail less among thousands changes nothing on screen.
                count: math.min(unread, 1000),
                builder: (context, unread) =>
                    Text('${capped(unread)} new', style: countStyle),
              ),
          ],
        ),
        if (summary case final summary?)
          Text(
            summary,
            maxLines: summaryLines,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: muted,
              height: 1.3,
            ),
          ),
      ],
    );
    final slots = [
      for (final control in controls)
        SizedBox(
          width: kMinInteractiveDimension,
          child: Center(heightFactor: 1, child: control),
        ),
    ];
    return ConstrainedBox(
      // Larger text makes it taller.
      constraints: BoxConstraints(
        minHeight: _minHeight + MediaQuery.textScalerOf(context).scale(36) - 36,
      ),
      child: Padding(
        // 2 above and below leaves a button its 48.
        padding: const EdgeInsets.fromLTRB(22, 2, 6, 2),
        child: LayoutBuilder(
          builder: (context, box) {
            // The name wraps between words, never inside one.
            final widest = name
                .split(' ')
                .map((word) => textSizeOf(context, word, nameStyle).width)
                .reduce(math.max);
            final beside =
                widest <=
                box.maxWidth -
                    _iconWidth -
                    _iconGap -
                    slots.length * kMinInteractiveDimension;
            final title = Row(
              children: [
                SizedBox(
                  width: _iconWidth,
                  child: Icon(icon, size: 20, color: iconColor),
                ),
                const SizedBox(width: _iconGap),
                Expanded(child: ExcludeSemantics(child: titles)),
                if (beside) ...slots,
              ],
            );
            if (beside) return title;
            // No room beside the name: the controls go below it.
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                title,
                Row(mainAxisAlignment: MainAxisAlignment.end, children: slots),
              ],
            );
          },
        ),
      ),
    );
  }
}
