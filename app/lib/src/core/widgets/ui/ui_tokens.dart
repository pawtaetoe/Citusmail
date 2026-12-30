// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';

/// How tightly controls are packed: [mouse] on desktops (36dp controls,
/// as a pointer is precise), [touch] on phones and tablets (44dp, a
/// finger's width).
enum CitusDensity {
  mouse,
  touch;

  /// [mouse] on Linux, Windows and macOS, [touch] elsewhere.
  static CitusDensity forPlatform(TargetPlatform platform) =>
      switch (platform) {
        TargetPlatform.linux ||
        TargetPlatform.windows ||
        TargetPlatform.macOS => mouse,
        _ => touch,
      };
}

/// The sizes of a control: small, medium (the default) and large.
enum CitusSize { sm, md, lg }

/// The shared component tokens, in one place: corner radii, control
/// heights and paddings, the focus ring, borders and the popover shadow.
/// The components in `core/widgets/ui/` read them, and so do the theme's
/// Material defaults (`CitusmailTheme`), so a Material widget left
/// somewhere matches its shared counterpart.
///
/// Neutral surfaces, 1px hairline borders, a subtle wash on hover and a
/// visible ring on keyboard focus; lagoon (primary) only for what acts.
@immutable
final class CitusTokens extends ThemeExtension<CitusTokens> {
  const CitusTokens({
    required this.density,
    required this.border,
    required this.input,
    required this.muted,
    required this.mutedForeground,
    required this.hover,
    required this.pressed,
    required this.ring,
    required this.popover,
    required this.popoverForeground,
    required this.shadow,
  });

  /// The tokens for [colors] at [density].
  factory CitusTokens.build(ColorScheme colors, CitusDensity density) {
    final light = colors.brightness == Brightness.light;
    return CitusTokens(
      density: density,
      border: colors.outlineVariant,
      input: Color.lerp(colors.outlineVariant, colors.outline, 0.3)!,
      muted: colors.surfaceContainer,
      mutedForeground: colors.onSurfaceVariant,
      hover: colors.onSurface.withValues(alpha: light ? 0.06 : 0.08),
      pressed: colors.onSurface.withValues(alpha: light ? 0.1 : 0.12),
      // Solid: at least 3:1 against every surface (WCAG 1.4.11).
      ring: colors.primary,
      popover: light ? colors.surfaceContainerLowest : colors.surfaceContainer,
      popoverForeground: colors.onSurface,
      shadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: light ? 0.08 : 0.32),
          blurRadius: 16,
          offset: const Offset(0, 6),
        ),
        BoxShadow(
          color: Colors.black.withValues(alpha: light ? 0.04 : 0.2),
          blurRadius: 3,
          offset: const Offset(0, 1),
        ),
      ],
    );
  }

  // Corner radii.

  /// Marks: thin bars, checkboxes, scrollbars.
  static const radiusMark = 4.0;

  /// Buttons, inputs, select triggers, segmented controls, list rows.
  static const radiusControl = 10.0;

  /// Menu items, chips and badges: a step rounder than square, inside a
  /// control or popover.
  static const radiusItem = 6.0;

  /// Cards, inline panels and banners, dialogs.
  static const radiusCard = 12.0;

  /// The top corners of bottom sheets.
  static const radiusSheet = 20.0;

  /// Menus and popovers: a menu item's radius plus the padding around
  /// it, so the corners run parallel.
  static const radiusPopover = radiusItem + popoverPadding;

  // The focus ring: 2px, in [ring], 2px clear of a control or inside a row.
  static const ringWidth = 2.0;
  static const ringOffset = 2.0;

  /// A popover's (menu's) inner padding, around its items.
  static const popoverPadding = 4.0;

  /// A menu item's padding: 8 above and below, 12 at the sides.
  static const itemPadding = EdgeInsets.symmetric(horizontal: 12, vertical: 8);

  /// The gap between a control's icon and its text.
  static const iconGap = 8.0;

  /// Mouse or touch: sets [height] and the paddings below.
  final CitusDensity density;

  /// Hairlines: cards, popovers, separators.
  final Color border;

  /// The border of what takes input: fields, select triggers, outline
  /// buttons (a shade stronger than [border]).
  final Color input;

  /// A quiet fill: secondary buttons, chips, the segmented track.
  final Color muted;

  /// Secondary text: hints, descriptions, a select's chevron.
  final Color mutedForeground;

  /// The wash under the pointer, on any surface.
  final Color hover;

  /// The wash while pressed.
  final Color pressed;

  /// The keyboard focus ring.
  final Color ring;

  /// Menus and popovers.
  final Color popover;
  final Color popoverForeground;

  /// The soft shadow of a popover.
  final List<BoxShadow> shadow;

  bool get dense => density == CitusDensity.mouse;

  /// How tall a control of [size] is at least (it grows with the text).
  double height([CitusSize size = CitusSize.md]) => switch ((density, size)) {
    (CitusDensity.mouse, CitusSize.sm) => 32,
    (CitusDensity.mouse, CitusSize.md) => 36,
    (CitusDensity.mouse, CitusSize.lg) => 40,
    (CitusDensity.touch, CitusSize.sm) => 36,
    (CitusDensity.touch, CitusSize.md) => 44,
    (CitusDensity.touch, CitusSize.lg) => 48,
  };

  /// A control's padding at its sides.
  double paddingX([CitusSize size = CitusSize.md]) => switch (size) {
    CitusSize.sm => 12,
    CitusSize.md => 14,
    CitusSize.lg => 16,
  };

  /// The size of a control's icon.
  double iconSize([CitusSize size = CitusSize.md]) => switch (size) {
    CitusSize.sm => 16,
    CitusSize.md => dense ? 16 : 18,
    CitusSize.lg => 20,
  };

  /// A menu item's height (at least): a finger's 48dp on touch.
  double get itemHeight => dense ? 32 : 48;

  /// On touch, what can be tapped takes taps over 48dp at least, even
  /// where it looks smaller; with a mouse it takes what it shows.
  MaterialTapTargetSize get tapTargetSize =>
      dense ? MaterialTapTargetSize.shrinkWrap : MaterialTapTargetSize.padded;

  /// The tokens of the theme around [context].
  static CitusTokens of(BuildContext context) {
    final theme = Theme.of(context);
    return theme.extension<CitusTokens>() ??
        CitusTokens.build(
          theme.colorScheme,
          CitusDensity.forPlatform(theme.platform),
        );
  }

  @override
  CitusTokens copyWith({CitusDensity? density}) => density == null
      ? this
      : CitusTokens(
          density: density,
          border: border,
          input: input,
          muted: muted,
          mutedForeground: mutedForeground,
          hover: hover,
          pressed: pressed,
          ring: ring,
          popover: popover,
          popoverForeground: popoverForeground,
          shadow: shadow,
        );

  @override
  CitusTokens lerp(CitusTokens? other, double t) {
    if (other == null) return this;
    Color mix(Color a, Color b) => Color.lerp(a, b, t)!;
    return CitusTokens(
      density: t < 0.5 ? density : other.density,
      border: mix(border, other.border),
      input: mix(input, other.input),
      muted: mix(muted, other.muted),
      mutedForeground: mix(mutedForeground, other.mutedForeground),
      hover: mix(hover, other.hover),
      pressed: mix(pressed, other.pressed),
      ring: mix(ring, other.ring),
      popover: mix(popover, other.popover),
      popoverForeground: mix(popoverForeground, other.popoverForeground),
      shadow: BoxShadow.lerpList(shadow, other.shadow, t) ?? other.shadow,
    );
  }
}
