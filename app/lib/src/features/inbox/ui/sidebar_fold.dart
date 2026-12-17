// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';
import 'package:mail_store/mail_store.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/theme/citusmail_theme.dart';
import '../../../core/widgets/ui/ui.dart';
import 'sidebar_entries.dart';

/// Which folding parts of the sidebar are open, remembered in the
/// settings store as a list of ids. Everything starts folded.
final class SidebarOpenSet {
  const SidebarOpenSet(this.store, this.setting);

  /// Account ids.
  static const accounts = StringListSetting('ui.openAccounts');

  /// Feature group ids ("found", "tools").
  static const groups = StringListSetting('ui.openSidebarGroups');

  final MailStore store;
  final StringListSetting setting;

  Set<String> _read() => setting.read(store.settings).toSet();

  bool contains(String id) => _read().contains(id);

  void set(String id, {required bool open}) {
    final ids = _read();
    open ? ids.add(id) : ids.remove(id);
    setting.write(store.settings, ids.toList());
  }
}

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

/// The header of a [SidebarFold]: a turning chevron, then [leading] (an
/// account's status dot), the title (cut short, with a tooltip, when
/// long), a problem on a second line, and a count. Screen readers hear
/// "Show …" or "Hide …"; Enter or Space folds it.
final class SidebarFoldHeader extends StatelessWidget {
  const SidebarFoldHeader({
    super.key,
    required this.title,
    required this.what,
    required this.open,
    required this.onToggle,
    this.tooltip,
    this.leading,
    this.problem,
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
  final String? tooltip;
  final Widget? leading;
  final String? problem;
  final int badge;

  /// Beside the header, outside the folding part (an account's menu).
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final colors = SidebarColors.of(context);
    final foldable = onToggle != null;
    final problem = this.problem;
    final row = ConstrainedBox(
      constraints: BoxConstraints(minHeight: SidebarSize.rowOf(context)),
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          SidebarSize.start,
          4,
          trailing == null ? SidebarSize.end : 0,
          4,
        ),
        child: Row(
          children: [
            if (foldable) ...[
              AnimatedRotation(
                turns: open ? 0 : -0.25,
                duration: CitusMotion.of(context, SidebarSize.fold),
                child: Icon(
                  AppIcons.expand,
                  size: SidebarSize.icon,
                  color: colors.muted,
                ),
              ),
              const SizedBox(width: SidebarSize.iconGap - 4),
            ],
            if (leading case final leading?) ...[
              leading,
              const SizedBox(width: 8),
            ],
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Tooltip(
                    message: tooltip ?? title,
                    excludeFromSemantics: true,
                    waitDuration: const Duration(milliseconds: 600),
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: heading
                          ? SidebarSectionHeading.style(context)
                          : Theme.of(context).textTheme.labelLarge
                                ?.copyWith(color: colors.text),
                    ),
                  ),
                  if (problem != null)
                    Text(
                      problem,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(color: colors.problem),
                    ),
                ],
              ),
            ),
            if (badge > 0) SidebarCount(badge),
          ],
        ),
      ),
    );
    final value = [if (badge > 0) '$badge unread', ?problem].join(', ');
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              container: true,
              button: foldable,
              header: !foldable,
              expanded: foldable ? open : null,
              label: foldable ? '${open ? 'Hide' : 'Show'} $what' : title,
              value: value.isEmpty ? null : value,
              excludeSemantics: true,
              onTap: onToggle,
              child: Material(
                color: Colors.transparent,
                borderRadius: BorderRadius.circular(CitusTokens.radiusControl),
                clipBehavior: Clip.antiAlias,
                child: foldable
                    ? InkWell(
                        hoverColor: colors.hover,
                        focusColor: colors.selected,
                        onTap: onToggle,
                        child: row,
                      )
                    : row,
              ),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}
