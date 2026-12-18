// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';

import '../../../app/app.dart' show appName;
import '../../../core/theme/app_icons.dart';
import '../../../core/theme/citusmail_theme.dart';
import '../../../core/widgets/citus_mark.dart';

/// The first run's welcome: the mark, the name and what $appName does,
/// in a few words. Beside the form on a wide window (on the sidebar's
/// spruce), above it on a phone.
final class SetupWelcome extends StatelessWidget {
  const SetupWelcome({super.key, required this.wide});

  final bool wide;

  static const promises = [
    (AppIcons.privacy, 'Blocks trackers and hides remote images'),
    (AppIcons.deliveries, 'Finds deliveries, bills and trips in your mail'),
    (AppIcons.lock, 'Your password stays on this device'),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ink = wide ? CitusPalette.onSpruce : theme.colorScheme.onSurface;
    final muted = wide
        ? CitusPalette.onSpruce.withValues(alpha: 0.78)
        : theme.colorScheme.onSurfaceVariant;
    final accent = wide ? CitusPalette.citrus : theme.colorScheme.primary;
    final body = Column(
      key: const ValueKey('welcome'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        CitusMark(size: wide ? 96 : 64),
        const SizedBox(height: 24),
        Text(
          'Welcome to $appName',
          style:
              (wide
                      ? theme.textTheme.headlineMedium
                      : theme.textTheme.headlineSmall)
                  ?.copyWith(color: ink),
        ),
        const SizedBox(height: 8),
        Text(
          'A calm, private mail app. It works with the email address you '
          'already have.',
          style: theme.textTheme.bodyLarge?.copyWith(color: muted),
        ),
        const SizedBox(height: 24),
        for (final (icon, text) in promises)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Row(
              children: [
                Icon(icon, size: 20, color: accent),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    text,
                    style: theme.textTheme.bodyMedium?.copyWith(color: ink),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
    if (!wide) return body;
    return ColoredBox(
      color: CitusPalette.spruce,
      child: SafeArea(
        right: false,
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(48),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: body,
            ),
          ),
        ),
      ),
    );
  }
}
