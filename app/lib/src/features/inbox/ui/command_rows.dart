// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import '../../../core/theme/citusmail_theme.dart';
import '../../../core/widgets/ui/ui_tokens.dart';
import 'command_catalog.dart';

/// A group's name over its rows.
final class CommandHeading extends StatelessWidget {
  const CommandHeading(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      container: true,
      header: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          CitusSpace.l + CitusSpace.xs,
          CitusSpace.m,
          CitusSpace.l,
          CitusSpace.xs,
        ),
        child: Text(
          text,
          style: theme.textTheme.labelMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

/// One result: its icon, name, where or what, and its shortcut.
final class CommandRow extends StatelessWidget {
  const CommandRow({
    super.key,
    required this.command,
    required this.label,
    required this.highlighted,
    required this.onHover,
    required this.onTap,
  });

  final Command command;
  final String label;
  final bool highlighted;
  final VoidCallback onHover;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final fore = highlighted ? colors.onSecondaryContainer : colors.onSurface;
    final muted = highlighted
        ? colors.onSecondaryContainer.withValues(alpha: 0.75)
        : colors.onSurfaceVariant;
    return Semantics(
      container: true,
      role: SemanticsRole.listItem,
      button: true,
      selected: highlighted,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: MouseRegion(
        onHover: (_) {
          if (!highlighted) onHover();
        },
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Container(
            // At least 40 px, taller with large text.
            constraints: const BoxConstraints(minHeight: 40),
            margin: const EdgeInsets.symmetric(horizontal: CitusSpace.s),
            padding: const EdgeInsets.symmetric(horizontal: CitusSpace.m),
            decoration: BoxDecoration(
              color: highlighted ? colors.secondaryContainer : null,
              borderRadius: BorderRadius.circular(CitusTokens.radiusControl),
            ),
            child: Row(
              children: [
                Icon(command.icon, size: 20, color: muted),
                const SizedBox(width: CitusSpace.m),
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: command.title,
                          style: TextStyle(
                            color: fore,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        if (command.subtitle case final more?)
                          TextSpan(
                            text: '   $more',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: muted,
                            ),
                          ),
                      ],
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium,
                  ),
                ),
                if (command.shortcut case final key?) ...[
                  const SizedBox(width: CitusSpace.s),
                  CommandKey(key),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A key, drawn as a small keycap.
final class CommandKey extends StatelessWidget {
  const CommandKey(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Container(
      constraints: const BoxConstraints(minWidth: 22),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        border: Border.all(color: colors.outlineVariant),
        borderRadius: BorderRadius.circular(CitusTokens.radiusItem),
      ),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: theme.textTheme.labelSmall?.copyWith(
          color: colors.onSurfaceVariant,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

/// How to use it, at the bottom.
final class CommandHints extends StatelessWidget {
  const CommandHints({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.labelSmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    Widget hint(String key, String what) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        CommandKey(key),
        const SizedBox(width: CitusSpace.xs),
        Text(what, style: style),
      ],
    );
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: CitusSpace.l,
        vertical: CitusSpace.s,
      ),
      child: Wrap(
        spacing: CitusSpace.l,
        runSpacing: CitusSpace.xs,
        children: [
          hint('↑ ↓', 'Move'),
          hint('Enter', 'Open'),
          hint('Tab', 'Next group'),
          hint('Esc', 'Close'),
        ],
      ),
    );
  }
}
