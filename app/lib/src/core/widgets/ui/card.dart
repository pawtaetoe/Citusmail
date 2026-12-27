// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';

import '../../theme/citusmail_theme.dart';
import 'focus_ring.dart';
import 'ui_tokens.dart';

/// A card: a raised surface with a hairline and 12dp corners, no shadow,
/// [padding] (16dp) inside and [margin] (6dp above and below) outside, so
/// cards in a list keep one rhythm. With [onTap] the whole card is a
/// button; [selected] outlines it in lagoon; [muted] gives it a quiet
/// grey fill (a card about the cards around it, as a summary).
final class CitusCard extends StatelessWidget {
  const CitusCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(CitusSpace.l),
    this.margin = const EdgeInsets.symmetric(vertical: 6),
    this.onTap,
    this.selected = false,
    this.muted = false,
    this.color,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry margin;
  final VoidCallback? onTap;
  final bool selected;
  final bool muted;

  /// A fill of its own (a row picked for a bulk action).
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final tokens = CitusTokens.of(context);
    Widget content = Padding(padding: padding, child: child);
    if (onTap != null) {
      content = InkWell(
        onTap: onTap,
        // Inside the border, which is drawn over the content.
        child: CitusEdgeRing.inset(
          radius: CitusTokens.radiusCard,
          color: tokens.ring,
          child: content,
        ),
      );
    }
    return Card(
      margin: margin,
      color: color ?? (muted ? colors.surfaceContainerHigh : null),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(CitusTokens.radiusCard),
        side: selected
            ? BorderSide(color: colors.primary, width: 2)
            : BorderSide(color: muted ? Colors.transparent : tokens.border),
      ),
      child: content,
    );
  }
}
