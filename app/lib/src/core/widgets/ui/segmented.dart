// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';

import '../../theme/citusmail_theme.dart';
import 'focus_ring.dart';
import 'ui_tokens.dart';

/// One choice of a [CitusSegmented].
@immutable
final class CitusSegment<T> {
  const CitusSegment(this.value, this.label, {this.icon, this.tooltip});

  final T value;
  final String label;
  final IconData? icon;
  final String? tooltip;
}

/// A few views of the same thing, one shown ("Recent" or "A–Z"): the
/// choices side by side on a quiet track, the chosen one raised onto
/// the page's surface. As tall as a button.
final class CitusSegmented<T> extends StatelessWidget {
  const CitusSegmented({
    super.key,
    required this.segments,
    required this.selected,
    required this.onChanged,
    this.expand = false,
  });

  final List<CitusSegment<T>> segments;
  final T selected;

  /// Picks another segment; null disables them all.
  final ValueChanged<T>? onChanged;

  /// Takes the full width, the segments sharing it equally.
  final bool expand;

  static const _inset = 3.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final tokens = CitusTokens.of(context);
    final duration = CitusMotion.of(context, CitusMotion.short);
    const inner = BorderRadius.all(
      Radius.circular(CitusTokens.radiusControl - _inset),
    );
    return Container(
      padding: const EdgeInsets.all(_inset),
      constraints: BoxConstraints(minHeight: tokens.height()),
      decoration: BoxDecoration(
        color: tokens.muted,
        borderRadius: BorderRadius.circular(CitusTokens.radiusControl),
      ),
      child: IntrinsicHeight(
        child: Row(
          mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final s in segments)
              // Short of room, they share it equally (labels wrap).
              Flexible(
                fit: expand ? FlexFit.tight : FlexFit.loose,
                child: _Segment(
                  segment: s,
                  on: s.value == selected,
                  duration: duration,
                  radius: inner,
                  colors: colors,
                  tokens: tokens,
                  text: theme.textTheme,
                  onTap: onChanged == null
                      ? null
                      : () {
                          if (s.value != selected) onChanged!(s.value);
                        },
                ),
              ),
          ],
        ),
      ),
    );
  }
}

final class _Segment<T> extends StatelessWidget {
  const _Segment({
    required this.segment,
    required this.on,
    required this.duration,
    required this.radius,
    required this.colors,
    required this.tokens,
    required this.text,
    required this.onTap,
  });

  final CitusSegment<T> segment;
  final bool on;
  final Duration duration;
  final BorderRadius radius;
  final ColorScheme colors;
  final CitusTokens tokens;
  final TextTheme text;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final foreground = on ? colors.onSurface : tokens.mutedForeground;
    Widget child = AnimatedContainer(
      duration: duration,
      decoration: BoxDecoration(
        // Raised: the lightest surface in light mode, a lighter one than
        // the track in the dark.
        color: on
            ? (colors.brightness == Brightness.light
                  ? colors.surfaceContainerLowest
                  : colors.surfaceContainerHighest)
            : Colors.transparent,
        borderRadius: radius,
        boxShadow: on
            ? [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.08),
                  blurRadius: 2,
                  offset: const Offset(0, 1),
                ),
              ]
            : const [],
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: radius,
          hoverColor: on ? Colors.transparent : tokens.hover,
          splashFactory: NoSplash.splashFactory,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (segment.icon != null) ...[
                  Icon(
                    segment.icon,
                    size: CitusTokens.iconSize,
                    color: foreground,
                  ),
                  const SizedBox(width: 6),
                ],
                Flexible(
                  // A long label takes a second line rather than being
                  // cut short.
                  child: Text(
                    segment.label,
                    maxLines: 2,
                    textAlign: TextAlign.center,
                    overflow: TextOverflow.ellipsis,
                    style: text.labelLarge?.copyWith(
                      color: foreground,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    child = Semantics(
      button: true,
      selected: on,
      inMutuallyExclusiveGroup: true,
      child: CitusFocusRing(
        radius: CitusTokens.radiusControl - 3,
        child: child,
      ),
    );
    return segment.tooltip == null
        ? child
        : Tooltip(message: segment.tooltip, child: child);
  }
}
