// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';

import '../../theme/app_icons.dart';
import '../../theme/citusmail_theme.dart';
import 'focus_ring.dart';
import 'ui_tokens.dart';

/// A small token: a recipient, an attached file, a filter, a suggested
/// reply. One shape for all (6dp corners, a hairline, a quiet fill, 28dp
/// tall with a mouse and 32dp on touch), doing one of three things:
///
/// * [onDeleted]: removable, with a small × (a recipient, a file);
/// * [onSelected]: switched on and off, filled in lagoon while
///   [selected] (a filter);
/// * [onPressed]: acts when tapped (a suggestion).
final class CitusChip extends StatelessWidget {
  const CitusChip({
    super.key,
    required this.label,
    this.icon,
    this.avatar,
    this.tooltip,
    this.onPressed,
    this.onDeleted,
    this.deleteTooltip,
    this.selected = false,
    this.onSelected,
    this.background,
    this.foreground,
    this.wrapLabel = false,
  });

  final Widget label;

  /// Shows the label whole, over more lines if needed (an address).
  final bool wrapLabel;
  final IconData? icon;

  /// A widget before the label instead of [icon] (a small avatar).
  final Widget? avatar;
  final String? tooltip;
  final VoidCallback? onPressed;
  final VoidCallback? onDeleted;

  /// What the × says (and screen readers read): "Remove" unless given.
  final String? deleteTooltip;
  final bool selected;
  final ValueChanged<bool>? onSelected;

  /// A fill and a text colour of its own (a risky attachment's warning
  /// colours), in place of the quiet grey.
  final Color? background;
  final Color? foreground;

  /// How tall a chip is (at least: it grows with the text).
  static double heightOf(CitusTokens tokens) => tokens.dense ? 28 : 32;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final tokens = CitusTokens.of(context);
    final on = selected && onSelected != null;
    final foreground = on
        ? colors.onPrimaryContainer
        : this.foreground ?? colors.onSurface;
    final tap =
        onPressed ?? (onSelected == null ? null : () => onSelected!(!selected));
    final iconSize = tokens.dense ? 14.0 : 16.0;
    final lead =
        avatar ??
        (on
            ? Icon(AppIcons.done, size: iconSize, color: foreground)
            : icon == null
            ? null
            : Icon(
                icon,
                size: iconSize,
                color: this.foreground ?? tokens.mutedForeground,
              ));
    const radius = BorderRadius.all(Radius.circular(CitusTokens.radiusItem));
    Widget chip = Material(
      color: on ? colors.primaryContainer : background ?? tokens.muted,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(
          color: on ? colors.primary.withValues(alpha: 0.4) : tokens.border,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: tap,
        canRequestFocus: tap != null,
        hoverColor: tokens.hover,
        highlightColor: tokens.pressed,
        splashFactory: tokens.dense ? NoSplash.splashFactory : null,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: heightOf(tokens)),
          child: Padding(
            padding: EdgeInsets.only(
              left: lead == null ? 10 : 8,
              right: onDeleted == null ? 10 : 2,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (lead != null) ...[lead, const SizedBox(width: 6)],
                Flexible(
                  child: Padding(
                    // Air around a label of two lines; one stays as tall.
                    padding: EdgeInsets.symmetric(vertical: wrapLabel ? 2 : 0),
                    child: DefaultTextStyle.merge(
                      style: theme.textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w500,
                        color: foreground,
                      ),
                      maxLines: wrapLabel ? null : 1,
                      overflow: wrapLabel ? null : TextOverflow.ellipsis,
                      child: label,
                    ),
                  ),
                ),
                if (onDeleted != null) _Remove(onDeleted!, deleteTooltip),
              ],
            ),
          ),
        ),
      ),
    );
    chip = Semantics(
      button: tap != null,
      selected: onSelected == null ? null : selected,
      child: CitusFocusRing(radius: CitusTokens.radiusItem, child: chip),
    );
    return tooltip == null ? chip : Tooltip(message: tooltip, child: chip);
  }
}

/// The × of a removable chip.
final class _Remove extends StatelessWidget {
  const _Remove(this.onPressed, this.tooltip);

  final VoidCallback onPressed;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final tokens = CitusTokens.of(context);
    final size = tokens.dense ? 22.0 : 28.0;
    return Padding(
      padding: const EdgeInsets.only(left: CitusSpace.xs),
      // A node of its own: merged into the chip's, "Remove" would be lost.
      child: Semantics(
        container: true,
        button: true,
        child: Tooltip(
          message: tooltip ?? 'Remove',
          child: InkResponse(
            onTap: onPressed,
            radius: size / 2,
            highlightShape: BoxShape.rectangle,
            borderRadius: BorderRadius.circular(CitusTokens.radiusMark),
            hoverColor: tokens.hover,
            // Inside: the chip clips what is around the ×.
            child: CitusEdgeRing(
              radius: CitusTokens.radiusMark,
              child: SizedBox.square(
                dimension: size,
                child: Icon(
                  AppIcons.close,
                  size: tokens.dense ? 14 : 16,
                  color: tokens.mutedForeground,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
