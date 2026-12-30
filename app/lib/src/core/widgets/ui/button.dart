// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';

import '../../theme/citusmail_theme.dart';
import 'chrome.dart';
import 'focus_ring.dart';
import 'ui_tokens.dart';

/// What a button says by its look, from loudest to quietest.
enum CitusButtonVariant {
  /// The one main action of a screen or dialog: lagoon, filled.
  primary,

  /// A second action beside the main one: a quiet grey fill.
  secondary,

  /// An action among equals, on a card or a toolbar: a hairline border.
  outline,

  /// An action that should not draw the eye (toolbars, "Cancel"): no
  /// border, no fill until hovered.
  ghost,

  /// An action that deletes or can't be undone: the error colour.
  destructive,

  /// The app's one brand action ("New message"): citrus, as everything
  /// time-sensitive.
  accent,

  /// Text that acts: lagoon, underlined on hover, no fill. The inline
  /// action of a banner, a card or a line of text ("Load images",
  /// "Unsnooze").
  link,
}

/// The app's button: one shape (8dp corners), one height per size and
/// density (36dp with a mouse, 44dp on touch at the default size), a
/// wash on hover and press, and a ring on keyboard focus. [variant] says
/// how loud it is, [size] how big; [icon] and [trailingIcon] sit beside
/// the label, and [loading] swaps the icon for a spinner (and ignores
/// taps meanwhile).
///
/// Built on Material's buttons (filled for [CitusButtonVariant.primary]
/// and [CitusButtonVariant.destructive], outlined for
/// [CitusButtonVariant.outline], text for the rest), so keyboard,
/// semantics and long presses work as anywhere in Flutter.
final class CitusButton extends StatelessWidget {
  const CitusButton({
    super.key,
    required this.onPressed,
    required Widget this.child,
    this.variant = CitusButtonVariant.primary,
    this.size = CitusSize.md,
    this.icon,
    this.trailingIcon,
    this.loading = false,
    this.tooltip,
    this.onLongPress,
    this.focusNode,
    this.autofocus = false,
    this.expand = false,
    this.shape,
    this.compact = false,
    this.flush = false,
  }) : _iconOnly = false;

  /// A square button with only [icon] in it, and a [tooltip] saying what
  /// it does (also its label for screen readers).
  const CitusButton.icon({
    super.key,
    required this.onPressed,
    required IconData this.icon,
    required String this.tooltip,
    this.variant = CitusButtonVariant.ghost,
    this.size = CitusSize.md,
    this.loading = false,
    this.onLongPress,
    this.focusNode,
    this.autofocus = false,
    this.shape,
    this.compact = false,
  }) : child = null,
       flush = false,
       trailingIcon = null,
       expand = false,
       _iconOnly = true;

  final VoidCallback? onPressed;
  final VoidCallback? onLongPress;

  /// The label (usually a [Text]).
  final Widget? child;
  final CitusButtonVariant variant;
  final CitusSize size;
  final IconData? icon;
  final IconData? trailingIcon;
  final bool loading;
  final String? tooltip;
  final FocusNode? focusNode;
  final bool autofocus;

  /// Takes the full width it is given.
  final bool expand;

  /// A shape of its own, for buttons joined to another (a split button).
  final OutlinedBorder? shape;

  /// Takes taps only over what it shows, even on touch (where buttons
  /// otherwise take them over 48dp): for a crowded toolbar.
  final bool compact;

  /// No padding at its sides, so its label lines up with the text above
  /// or beside it (a link under a paragraph). Still as tall as the
  /// others.
  final bool flush;

  final bool _iconOnly;

  /// The fill (none for outline, ghost and link) and the text colour of
  /// a [variant] button; also for what is a button in other clothes (the
  /// phone's floating New message).
  static (Color?, Color) colorsFor(
    ColorScheme colors,
    CitusButtonVariant variant,
  ) => switch (variant) {
    CitusButtonVariant.primary => (colors.primary, colors.onPrimary),
    CitusButtonVariant.secondary => (
      colors.surfaceContainerHigh,
      colors.onSurface,
    ),
    CitusButtonVariant.outline => (null, colors.onSurface),
    CitusButtonVariant.ghost => (null, colors.onSurface),
    CitusButtonVariant.destructive => (colors.error, colors.onError),
    CitusButtonVariant.accent => (CitusPalette.citrus, CitusPalette.onCitrus),
    CitusButtonVariant.link => (null, colors.primary),
  };

  /// The style of a [variant] button of [size]: also the theme's default
  /// for Material's own buttons (see `CitusmailTheme`).
  static ButtonStyle styleFor(
    ColorScheme colors,
    TextTheme text,
    CitusTokens tokens,
    CitusButtonVariant variant, {
    CitusSize size = CitusSize.md,
    bool iconOnly = false,
  }) {
    final (background, foreground) = colorsFor(colors, variant);
    final filled = background != null;
    final (Color hover, Color pressed) = filled
        ? (
            foreground.withValues(alpha: 0.1),
            foreground.withValues(alpha: 0.16),
          )
        : (tokens.hover, tokens.pressed);
    final link = variant == CitusButtonVariant.link;
    final height = tokens.height(size);
    final label = (size == CitusSize.sm ? text.labelMedium : text.labelLarge)
        ?.copyWith(fontWeight: FontWeight.w600);
    return ButtonStyle(
      minimumSize: WidgetStatePropertyAll(
        Size(iconOnly ? height : (link ? 0 : 64), height),
      ),
      padding: WidgetStatePropertyAll(
        iconOnly
            ? EdgeInsets.zero
            : EdgeInsets.symmetric(
                horizontal: link
                    ? (size == CitusSize.sm ? CitusSpace.s : CitusSpace.m)
                    : tokens.paddingX(size),
              ),
      ),
      shape: const WidgetStatePropertyAll(
        RoundedRectangleBorder(
          borderRadius: BorderRadius.all(
            Radius.circular(CitusTokens.radiusControl),
          ),
        ),
      ),
      side: WidgetStateProperty.resolveWith(
        (states) => variant == CitusButtonVariant.outline
            ? BorderSide(
                color: states.contains(WidgetState.disabled)
                    ? tokens.border
                    : tokens.input,
              )
            : BorderSide.none,
      ),
      backgroundColor: WidgetStateProperty.resolveWith(
        (states) => background == null
            ? Colors.transparent
            : states.contains(WidgetState.disabled)
            ? background.withValues(alpha: 0.5)
            : background,
      ),
      foregroundColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.disabled)
            ? foreground.withValues(alpha: 0.5)
            : foreground,
      ),
      iconColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.disabled)
            ? foreground.withValues(alpha: 0.5)
            : foreground,
      ),
      overlayColor: WidgetStateProperty.resolveWith((states) {
        if (link) return Colors.transparent;
        if (states.contains(WidgetState.pressed)) return pressed;
        if (states.contains(WidgetState.hovered)) return hover;
        return Colors.transparent;
      }),
      textStyle: WidgetStateProperty.resolveWith(
        (states) => link && states.contains(WidgetState.hovered)
            ? label?.copyWith(decoration: TextDecoration.underline)
            : label,
      ),
      iconSize: WidgetStatePropertyAll(tokens.iconSize(size)),
      elevation: const WidgetStatePropertyAll(0),
      shadowColor: const WidgetStatePropertyAll(Colors.transparent),
      surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
      visualDensity: VisualDensity.standard,
      tapTargetSize: tokens.tapTargetSize,
      splashFactory: tokens.dense ? NoSplash.splashFactory : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    var tokens = CitusTokens.of(context);
    var colors = theme.colorScheme;
    // On the spruce chrome, unfilled buttons are its text colour.
    final chrome = CitusChrome.maybeOf(context);
    if (chrome != null &&
        (variant == CitusButtonVariant.ghost ||
            variant == CitusButtonVariant.link)) {
      colors = colors.copyWith(onSurface: chrome.text, primary: chrome.text);
      tokens = CitusTokens.build(colors, tokens.density);
    }
    var style =
        styleFor(
          colors,
          theme.textTheme,
          tokens,
          variant,
          size: size,
          iconOnly: _iconOnly,
        ).copyWith(
          animationDuration: CitusMotion.of(context, CitusMotion.short),
          backgroundBuilder: CitusEdgeRing.none,
        );
    if (flush) {
      style = style.copyWith(
        padding: const WidgetStatePropertyAll(EdgeInsets.zero),
        minimumSize: WidgetStatePropertyAll(Size(0, tokens.height(size))),
      );
    }
    if (compact) {
      style = style.copyWith(tapTargetSize: MaterialTapTargetSize.shrinkWrap);
    }
    if (shape case final shape?) {
      style = style.copyWith(shape: WidgetStatePropertyAll(shape));
    }
    final enabled = onPressed != null && !loading;
    if (loading) {
      // Busy, not unavailable: keep the full colours so the label reads.
      style = style.copyWith(
        backgroundColor: WidgetStatePropertyAll(
          style.backgroundColor?.resolve({}),
        ),
        foregroundColor: WidgetStatePropertyAll(
          style.foregroundColor?.resolve({}),
        ),
      );
    }
    final iconSize = tokens.iconSize(size);
    final Widget? lead = loading
        ? SizedBox.square(
            dimension: iconSize,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: style.foregroundColor?.resolve({}),
            ),
          )
        : icon == null
        ? null
        : Icon(icon);
    final Widget content = _iconOnly
        ? Semantics(label: tooltip, child: lead)
        : Row(
            mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (lead != null) ...[
                lead,
                const SizedBox(width: CitusTokens.iconGap),
              ],
              Flexible(child: child!),
              if (trailingIcon != null) ...[
                const SizedBox(width: CitusTokens.iconGap - 2),
                Icon(trailingIcon),
              ],
            ],
          );
    final pressed = enabled ? onPressed : null;
    final longPress = enabled ? onLongPress : null;
    Widget button = switch (variant) {
      CitusButtonVariant.primary ||
      CitusButtonVariant.destructive ||
      CitusButtonVariant.accent => FilledButton(
        style: style,
        clipBehavior: Clip.none,
        onPressed: pressed,
        onLongPress: longPress,
        focusNode: focusNode,
        autofocus: autofocus,
        child: content,
      ),
      CitusButtonVariant.outline => OutlinedButton(
        style: style,
        clipBehavior: Clip.none,
        onPressed: pressed,
        onLongPress: longPress,
        focusNode: focusNode,
        autofocus: autofocus,
        child: content,
      ),
      _ => TextButton(
        style: style,
        clipBehavior: Clip.none,
        onPressed: pressed,
        onLongPress: longPress,
        focusNode: focusNode,
        autofocus: autofocus,
        child: content,
      ),
    };
    if (expand) button = SizedBox(width: double.infinity, child: button);
    button = CitusFocusRing(child: button);
    return tooltip == null
        ? button
        // The tooltip also names it for screen readers.
        : Tooltip(message: tooltip, child: button);
  }
}
