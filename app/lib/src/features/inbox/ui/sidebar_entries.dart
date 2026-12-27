// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';

import '../../../core/theme/citusmail_theme.dart';
import '../../../core/widgets/motion/motion.dart';
import '../../../core/widgets/ui/ui.dart';

/// One size for every row, icon and step of indentation in the sidebar,
/// so it reads as one list.
abstract final class SidebarSize {
  /// Height of an entry or a folding header (and so its tap target).
  static const row = 40.0;

  /// [row], or taller on the phone's Folders tab, for the thumb.
  static double rowOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SidebarTall>() == null
      ? row
      : 48;

  static const icon = 20.0;
  static const iconGap = 12.0;

  /// One level of nesting (a folder in a folder, an entry in a group).
  static const indent = 16.0;

  /// From the row's edge to its icon or chevron.
  static const start = 12.0;

  /// From the row's edge to its count.
  static const end = 10.0;

  /// Above and below what a row holds.
  static const inset = 6.0;

  /// How long folding takes: enough to see where things went.
  static const fold = CitusMotion.fold;
}

/// Marks the phone's Folders tab, where rows are taller.
final class SidebarTall extends InheritedWidget {
  const SidebarTall({super.key, required super.child});

  @override
  bool updateShouldNotify(SidebarTall oldWidget) => false;
}

/// A small, muted label over a group of entries.
final class SidebarSectionHeading extends StatelessWidget {
  const SidebarSectionHeading(this.text, {super.key});

  final String text;

  /// Small, muted, a little spaced: also the style of the folding group
  /// headings below the accounts.
  static TextStyle? style(BuildContext context) =>
      Theme.of(context).textTheme.labelMedium?.copyWith(
        color: SidebarColors.of(context).muted,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.4,
      );

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 12, 12, 2),
    child: Semantics(
      header: true,
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: style(context),
      ),
    ),
  );
}

/// A count, right-aligned in its row. Large ones read "999+".
final class SidebarCount extends StatelessWidget {
  const SidebarCount(this.count, {super.key, this.unread = false});

  final int count;

  /// Screen readers hear the whole number and "unread".
  final bool unread;

  @override
  Widget build(BuildContext context) {
    final colors = SidebarColors.of(context);
    return Container(
      constraints: const BoxConstraints(minWidth: 24),
      margin: const EdgeInsets.only(left: 8),
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: colors.badge,
        borderRadius: BorderRadius.circular(CitusTokens.radiusControl),
      ),
      child: CountSwitcher(
        count: count,
        builder: (context, count) => Text(
          count > 999 ? '999+' : '$count',
          semanticsLabel: unread ? '$count unread' : null,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.labelMedium
              ?.copyWith(color: colors.onBadge, fontWeight: FontWeight.w600),
        ),
      ),
    );
  }
}

/// The box of every entry and folding header: one shape, one least height
/// and one look for hover, focus and [selected]. Without [onTap] it is
/// only the box.
final class SidebarRowBox extends StatelessWidget {
  const SidebarRowBox({
    super.key,
    required this.onTap,
    required this.child,
    this.selected = false,
  });

  final VoidCallback? onTap;
  final Widget child;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final colors = SidebarColors.of(context);
    return Material(
      color: selected ? colors.selected : Colors.transparent,
      borderRadius: BorderRadius.circular(CitusTokens.radiusControl),
      // Not clipped: a button at the row's end has its focus ring around it.
      child: InkWell(
        borderRadius: BorderRadius.circular(CitusTokens.radiusControl),
        hoverColor: colors.hover,
        focusColor: colors.selected,
        onTap: onTap,
        child: CitusEdgeRing(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: SidebarSize.rowOf(context)),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// A place to go: an icon, a label and an unread count.
final class SidebarEntry extends StatelessWidget {
  const SidebarEntry({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.indent = 0,
    this.badge = 0,
    this.badgeIsUnread = false,
    this.selected = false,
    this.bold = false,
    this.detail,
    this.detailColor,
    this.dot,
  });

  final IconData icon;
  final String label;

  /// A short second line under [label] (a status), in [detailColor].
  final String? detail;
  final Color? detailColor;

  /// A status dot at the end of the row.
  final Color? dot;
  final int indent;
  final int badge;
  final bool badgeIsUnread;
  final bool selected;
  final bool bold;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = SidebarColors.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Semantics(
        button: true,
        selected: selected,
        child: SidebarRowBox(
          selected: selected,
          onTap: onTap,
          child: Stack(
            alignment: AlignmentDirectional.centerStart,
            children: [
              // Where you are, without relying on colour alone.
              if (selected)
                Positioned(
                  left: 0,
                  top: 9,
                  bottom: 9,
                  child: Container(
                    width: 3,
                    decoration: BoxDecoration(
                      color: colors.indicator,
                      borderRadius: BorderRadius.circular(
                        CitusTokens.radiusMark,
                      ),
                    ),
                  ),
                ),
              Padding(
                padding: EdgeInsets.fromLTRB(
                  SidebarSize.start + indent * SidebarSize.indent,
                  SidebarSize.inset,
                  SidebarSize.end,
                  SidebarSize.inset,
                ),
                child: Row(
                  children: [
                    Icon(
                      icon,
                      size: SidebarSize.icon,
                      color: selected ? colors.text : colors.muted,
                    ),
                    const SizedBox(width: SidebarSize.iconGap),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodyMedium
                                ?.copyWith(
                                  color: colors.text,
                                  fontWeight: bold || selected
                                      ? FontWeight.w600
                                      : FontWeight.w400,
                                ),
                          ),
                          if (detail != null)
                            Text(
                              detail!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(
                                    color: detailColor ?? colors.muted,
                                  ),
                            ),
                        ],
                      ),
                    ),
                    if (dot != null)
                      Container(
                        width: 8,
                        height: 8,
                        margin: const EdgeInsetsDirectional.only(start: 8),
                        decoration: BoxDecoration(
                          color: dot,
                          shape: BoxShape.circle,
                        ),
                      ),
                    if (badge > 0) SidebarCount(badge, unread: badgeIsUnread),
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
