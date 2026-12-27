// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/theme/spacing.dart';
import '../../../core/widgets/ui/ui.dart';
import 'settings_catalog.dart';

/// Looks like a search field; opens the settings search.
final class SettingsSearchButton extends StatelessWidget {
  const SettingsSearchButton({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: 'Search settings',
      excludeSemantics: true,
      child: Material(
        color: colors.surfaceContainer,
        borderRadius: BorderRadius.circular(CitusTokens.radiusControl),
        child: InkWell(
          key: const ValueKey('settings-search'),
          borderRadius: BorderRadius.circular(CitusTokens.radiusControl),
          onTap: onTap,
          child: CitusEdgeRing(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                children: [
                  Icon(
                    AppIcons.search,
                    size: 20,
                    color: colors.onSurfaceVariant,
                  ),
                  const SizedBox(width: 12),
                  Flexible(
                    child: Text(
                      'Search settings',
                      style: TextStyle(color: colors.onSurfaceVariant),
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

/// The groups, beside the settings (wider screens).
final class SettingsRail extends StatelessWidget {
  const SettingsRail({
    super.key,
    required this.current,
    required this.onSearch,
    required this.onSelect,
  });

  final String current;
  final VoidCallback onSearch;
  final void Function(String section) onSelect;

  static const _row = 44.0;

  /// Rows on a short window, before the groups become a list.
  static const _compactRow = 36.0;

  // What a row holds beside its name: insets, icon and gaps.
  static const _besideName = 8 + 14 + 20 + 12 + 14 + 8.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      // A list only when it doesn't fit even with shorter rows (a short
      // window), so the page has one scrolling part.
      final style = Theme.of(context).textTheme.labelLarge;
      final names = [
        for (final s in SettingsCatalog.sections)
          _nameHeight(context, s.shortTitle, style, constraints.maxWidth),
      ];
      // The search box grows with its text too; one row is to spare.
      final search = 40 + MediaQuery.textScalerOf(context).scale(24);
      double height(double row) => names.fold(
        search + row + 2,
        (sum, name) => sum + math.max(row, name) + 2,
      );
      final room = constraints.maxHeight;
      final row = room >= height(_row) ? _row : _compactRow;
      final children = _children(context, row);
      return room >= height(row)
          ? Column(children: children)
          : ListView(children: children);
    },
  );

  // Larger text wraps a name onto more lines.
  double _nameHeight(
    BuildContext context,
    String name,
    TextStyle? style,
    double width,
  ) {
    final painter = TextPainter(
      text: TextSpan(text: name, style: style),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout(maxWidth: math.max(0, width - _besideName));
    final height = painter.height;
    painter.dispose();
    return height + 2 * CitusSpace.xs;
  }

  List<Widget> _children(BuildContext context, double row) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
        child: SettingsSearchButton(onTap: onSearch),
      ),
      for (final s in SettingsCatalog.sections)
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 2),
          child: Material(
            color: s.id == current
                ? colors.secondaryContainer
                : Colors.transparent,
            borderRadius: BorderRadius.circular(row / 2),
            child: InkWell(
              key: ValueKey('settings-rail-${s.id}'),
              borderRadius: BorderRadius.circular(row / 2),
              onTap: () => onSelect(s.id),
              child: CitusEdgeRing(
                radius: row / 2,
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: row),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: CitusSpace.xs,
                    ),
                    child: Row(
                      children: [
                        const SizedBox(width: 14),
                        Icon(s.icon, size: 20, color: colors.onSurfaceVariant),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            s.shortTitle,
                            style: theme.textTheme.labelLarge?.copyWith(
                              color: s.id == current
                                  ? colors.onSecondaryContainer
                                  : colors.onSurface,
                            ),
                          ),
                        ),
                        const SizedBox(width: 14),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
    ];
  }
}

/// The settings search: names, and other words for them.
final class SettingsSearch extends StatefulWidget {
  const SettingsSearch({
    super.key,
    required this.android,
    required this.canDiscover,
  });

  final bool android;

  /// Offers "All features" when nothing matches.
  final bool canDiscover;

  /// Returned to open "All features".
  static const discover = SettingId.seeAllFeatures;

  @override
  State<SettingsSearch> createState() => _SettingsSearchState();
}

final class _SettingsSearchState extends State<SettingsSearch> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = TextStyle(color: theme.colorScheme.onSurfaceVariant);
    final query = _text.text.trim();
    final found = SettingsCatalog.search(query, android: widget.android);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: TextField(
            controller: _text,
            autofocus: true,
            textInputAction: TextInputAction.search,
            decoration: const InputDecoration(
              hintText: 'Search settings',
              prefixIcon: Icon(AppIcons.search, size: 20),
            ),
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) {
              if (found.isNotEmpty) Navigator.pop(context, found.first.id);
            },
          ),
        ),
        Expanded(
          child: query.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(20),
                  child: Text(
                    'Type what you are looking for, in your own words: '
                    '"dark mode", "PIN", "spam", "signature"…',
                    style: muted,
                  ),
                )
              : found.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('No setting matches "$query".', style: muted),
                      if (widget.canDiscover)
                        CitusButton(
                          variant: CitusButtonVariant.link,
                          onPressed: () =>
                              Navigator.pop(context, SettingsSearch.discover),
                          child: const Text('See all features'),
                        ),
                    ],
                  ),
                )
              : ListView(
                  children: [
                    for (final e in found)
                      ListTile(
                        title: Text(e.title),
                        subtitle: Text(
                          e.advanced
                              ? 'Help & about › Advanced'
                              : SettingsCatalog.section(e.section).title,
                        ),
                        onTap: () => Navigator.pop(context, e.id),
                      ),
                  ],
                ),
        ),
      ],
    );
  }
}

/// A setting found by the search: tinted, so the eye lands on it.
final class SettingHighlight extends StatelessWidget {
  const SettingHighlight({super.key, required this.on, required this.child});

  final bool on;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    // A Material of its own, so the tile's ink still shows on it.
    return Material(
      type: on ? MaterialType.canvas : MaterialType.transparency,
      color: on ? colors.primaryContainer : null,
      shape: on
          ? Border(left: BorderSide(color: colors.primary, width: 3))
          : null,
      child: child,
    );
  }
}
