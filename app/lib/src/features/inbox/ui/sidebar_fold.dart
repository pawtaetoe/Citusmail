// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/theme/citusmail_theme.dart';
import '../../../core/widgets/text_size.dart';
import '../state/sidebar_open_set.dart';
import 'sidebar_entries.dart';

/// A header and the entries under it, folding away the same way
/// everywhere: the chevron turns, the entries slide in or out, and the
/// choice is remembered in [memory] (null: it doesn't fold). Folded, the
/// entry being shown stays in sight, so it's clear where the list comes
/// from.
final class SidebarFold extends StatefulWidget {
  const SidebarFold({
    super.key,
    required this.memory,
    required this.id,
    required this.header,
    required this.children,
  });

  final SidebarOpenSet? memory;
  final String id;

  /// The header, given whether it's open and how to fold it (null when it
  /// doesn't fold).
  final Widget Function(bool open, VoidCallback? toggle) header;
  final List<Widget> children;

  @override
  State<SidebarFold> createState() => _FoldState();
}

final class _FoldState extends State<SidebarFold> {
  late bool _open = widget.memory?.contains(widget.id) ?? true;

  /// Scrolls what was just opened into view once it has slid open.
  bool _reveal = false;

  void _toggle() {
    setState(() => _open = !_open);
    _reveal = _open;
    widget.memory?.set(widget.id, open: _open);
  }

  void _revealOpened() {
    if (!_reveal) return;
    _reveal = false;
    // After this frame's layout, when the new size is known.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final scrollable = Scrollable.maybeOf(context);
      final height = context.size?.height;
      if (scrollable == null || height == null) return;
      // All of it if it fits; otherwise its header at the top.
      final fits = height <= scrollable.position.viewportDimension;
      Scrollable.ensureVisible(
        context,
        duration: CitusMotion.of(context, SidebarSize.fold),
        alignmentPolicy: fits
            ? ScrollPositionAlignmentPolicy.keepVisibleAtEnd
            : ScrollPositionAlignmentPolicy.explicit,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final foldable = widget.memory != null;
    final open = !foldable || _open;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        widget.header(open, foldable ? _toggle : null),
        AnimatedSize(
          duration: CitusMotion.of(context, SidebarSize.fold),
          curve: CitusMotion.standard,
          alignment: Alignment.topCenter,
          onEnd: _revealOpened,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: open
                ? widget.children
                : [
                    for (final child in widget.children)
                      if (child is SidebarEntry && child.selected) child,
                  ],
          ),
        ),
      ],
    );
  }
}

/// The header of a [SidebarFold].
/// - Screen readers hear "Show …" or "Hide …".
/// - Enter or Space folds it.
/// - With [onOpen], the row opens and its chevron is a button of its own.
final class SidebarFoldHeader extends StatelessWidget {
  const SidebarFoldHeader({
    super.key,
    required this.title,
    required this.what,
    required this.open,
    required this.onToggle,
    this.onOpen,
    this.tooltip,
    this.detail,
    this.leading,
    this.status,
    this.problem,
    this.onProblem,
    this.badge = 0,
    this.trailing,
    this.heading = false,
  });

  final String title;

  /// What folds, for screen readers: "Show $what".
  final String what;

  /// A group heading (small, muted, like [SidebarSectionHeading]) rather than
  /// an account's name.
  final bool heading;
  final bool open;

  /// Null when it doesn't fold: then it is a plain heading.
  final VoidCallback? onToggle;

  /// A tap on the row; then only the chevron folds.
  final VoidCallback? onOpen;
  final String? tooltip;

  /// Muted, under [title] (the address of an account shown by name).
  final String? detail;
  final Widget? leading;

  /// What [leading] shows, for screen readers.
  final String? status;
  final String? problem;

  /// A tap on [problem] (an account's: sign in again).
  final VoidCallback? onProblem;
  final int badge;

  /// At the end of the row, with a tap of its own (an account's menu).
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final colors = SidebarColors.of(context);
    final foldable = onToggle != null;
    final problem = this.problem;
    final onOpen = this.onOpen;
    final chevron = AnimatedRotation(
      turns: open ? 0 : -0.25,
      duration: CitusMotion.of(context, SidebarSize.fold),
      child: Icon(AppIcons.expand, size: SidebarSize.icon, color: colors.muted),
    );
    final row = Padding(
      padding: EdgeInsets.fromLTRB(
        // Clear of the arrow's focus ring.
        onOpen == null ? SidebarSize.start : 4,
        SidebarSize.inset,
        // Keeps the count clear of the button's hover and focus ring.
        trailing == null ? SidebarSize.end : SidebarSize.inset,
        SidebarSize.inset,
      ),
      child: Row(
        children: [
          if (foldable && onOpen == null) ...[
            chevron,
            const SizedBox(width: SidebarSize.iconGap - 4),
          ],
          if (leading case final leading?) ...[
            leading,
            const SizedBox(width: 4),
          ],
          Expanded(
            child: _WithCount(
              count: badge,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Tooltip(
                    message: tooltip ?? title,
                    excludeFromSemantics: true,
                    waitDuration: const Duration(milliseconds: 600),
                    child: heading
                        ? Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: SidebarSectionHeading.style(context),
                          )
                        : _AccountText(
                            title,
                            style: Theme.of(context).textTheme.labelLarge
                                ?.copyWith(color: colors.text),
                          ),
                  ),
                  if (detail case final detail?)
                    _AccountText(
                      detail,
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(color: colors.muted),
                    ),
                  if (problem != null)
                    _ProblemLine(text: problem, onTap: onProblem),
                ],
              ),
            ),
          ),
        ],
      ),
    );
    final value = [
      if (badge > 0) '$badge unread',
      ?problem ?? status,
    ].join(', ');
    final name = [title, ?detail].join(', ');
    final fold = '${open ? 'Hide' : 'Show'} $what';
    final onTap = onOpen ?? onToggle;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Semantics(
        container: true,
        button: foldable,
        header: !foldable,
        expanded: foldable && onOpen == null ? open : null,
        label: switch (onOpen) {
          null when foldable => fold,
          null => name,
          _ => 'Inbox of $name',
        },
        value: value.isEmpty ? null : value,
        onTap: onTap,
        child: SidebarRowBox(
          onTap: onTap,
          child: Row(
            children: [
              if (foldable && onOpen != null)
                Semantics(
                  container: true,
                  expanded: open,
                  child: SidebarRowButton(
                    tooltip: fold,
                    onPressed: onToggle,
                    start: SidebarSize.start,
                    child: chevron,
                  ),
                ),
              Expanded(child: ExcludeSemantics(child: row)),
              // A node of its own, so its name isn't added to the header's.
              if (trailing case final trailing?)
                Semantics(container: true, child: trailing),
            ],
          ),
        ),
      ),
    );
  }
}

/// [count] beside the row's text, or below it where room is short.
final class _WithCount extends StatelessWidget {
  const _WithCount({required this.count, required this.child});

  final int count;
  final Widget child;

  /// In letter heights: "999+" and a name of some 15 letters.
  static const _room = 11;

  @override
  Widget build(BuildContext context) {
    if (count == 0) return child;
    final end = SidebarCount(count);
    final letter = MediaQuery.textScalerOf(context)
        .scale(Theme.of(context).textTheme.labelLarge?.fontSize ?? 14);
    return LayoutBuilder(
      builder: (context, constraints) => constraints.maxWidth >= _room * letter
          ? Row(
              children: [
                Expanded(child: child),
                end,
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                child,
                Align(alignment: Alignment.centerRight, child: end),
              ],
            ),
    );
  }
}

/// Shown in full; a long address puts its domain on its own line.
final class _AccountText extends StatelessWidget {
  const _AccountText(this.text, {required this.style});

  final String text;
  final TextStyle? style;

  /// After a dot or underscore, where a long part may go on below.
  static final _breaks = RegExp('(?<=[._])');

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final line = textSizeOf(
        context,
        text,
        DefaultTextStyle.of(context).style.merge(style),
      );
      final fits = line.width <= constraints.maxWidth;
      return Text.rich(
        TextSpan(
          text: fits
              ? text
              : text.replaceAll(_breaks, '\u200B').replaceFirst('@', '\n@'),
          // Without the breaks.
          semanticsLabel: text,
        ),
        style: style,
      );
    },
  );
}

/// A problem under a [SidebarFoldHeader]'s title; with [onTap], a tap
/// fixes it (the account menu offers the same, for screen readers and
/// keyboards).
final class _ProblemLine extends StatelessWidget {
  const _ProblemLine({required this.text, this.onTap});

  final String text;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final line = Text(
      text,
      style: Theme.of(context).textTheme.bodySmall
          ?.copyWith(color: SidebarColors.of(context).problem),
    );
    final onTap = this.onTap;
    if (onTap == null) return line;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: line,
      ),
    );
  }
}
