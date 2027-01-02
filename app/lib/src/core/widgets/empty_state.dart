// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';

import '../../core/widgets/ui/ui.dart';
import '../theme/citusmail_theme.dart';
import 'avatar.dart';
import 'word_fit_text.dart';

/// What a list shows when there is nothing in it: a blank stamp, one line
/// saying so, and, where it helps, a hint and something to do about it.
final class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.text,
    this.hint,
    this.action,
    this.onAction,
  });

  final IconData icon;
  final String text;

  /// A second, muted line: what to do or why it is empty.
  final String? hint;

  /// A button under the hint (needs [onAction]).
  final String? action;
  final VoidCallback? onAction;

  // The stamp's width beside 16 px text.
  static const _stampWidth = 64.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final hint = this.hint;
    final action = this.action;
    return Center(
      // Scrolls when large text leaves less room than it needs.
      child: SingleChildScrollView(
        primary: false,
        child: Padding(
          padding: const EdgeInsets.all(CitusSpace.xxl),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Avatar.blank(icon: icon, size: _stampWidth),
                const SizedBox(height: CitusSpace.l),
                WordFitText(
                  text,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleLarge!.copyWith(
                    color: colors.onSurface,
                  ),
                ),
                if (hint != null) ...[
                  const SizedBox(height: CitusSpace.xs),
                  Text(
                    hint,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
                if (action != null && onAction != null) ...[
                  const SizedBox(height: CitusSpace.l),
                  CitusButton(
                    variant: CitusButtonVariant.outline,
                    onPressed: onAction,
                    child: Text(action),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
