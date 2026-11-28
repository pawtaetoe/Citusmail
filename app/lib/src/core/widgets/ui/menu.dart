// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';

import '../../theme/app_icons.dart';
import 'button.dart';
import 'ui_tokens.dart';

/// A popover menu under whatever [builder] makes (its trigger): a
/// bordered panel with a soft shadow and 4dp of padding around its
/// [items] ([CitusMenuItem], [CitusMenuSeparator], [CitusMenuLabel]).
///
/// The keyboard works as in any menu: arrows move, Enter picks, Escape
/// closes and gives focus back to the trigger. A tap outside closes it.
final class CitusMenu extends StatelessWidget {
  const CitusMenu({
    super.key,
    required this.items,
    required this.builder,
    this.controller,
    this.minWidth,
    this.onOpen,
    this.onClose,
  });

  final List<Widget> items;

  /// The trigger; it opens the menu with `controller.open()` (or
  /// `toggleOpen()`).
  final Widget Function(BuildContext context, MenuController controller)
  builder;
  final MenuController? controller;

  /// The panel's least width (a select's: its trigger's).
  final double? minWidth;
  final VoidCallback? onOpen;
  final VoidCallback? onClose;

  /// The panel around a menu's items: the theme's default for Material's
  /// menus too.
  static MenuStyle styleFor(
    ColorScheme colors,
    CitusTokens tokens, {
    double? minWidth,
  }) => MenuStyle(
    backgroundColor: WidgetStatePropertyAll(tokens.popover),
    surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
    shadowColor: WidgetStatePropertyAll(
      Colors.black.withValues(
        alpha: colors.brightness == Brightness.light ? 0.35 : 0.7,
      ),
    ),
    elevation: const WidgetStatePropertyAll(6),
    padding: const WidgetStatePropertyAll(
      EdgeInsets.all(CitusTokens.popoverPadding),
    ),
    minimumSize: WidgetStatePropertyAll(Size(minWidth ?? 160, 0)),
    side: WidgetStatePropertyAll(BorderSide(color: tokens.border)),
    shape: const WidgetStatePropertyAll(
      RoundedRectangleBorder(
        borderRadius: BorderRadius.all(
          Radius.circular(CitusTokens.radiusPopover),
        ),
      ),
    ),
    visualDensity: VisualDensity.standard,
  );

  @override
  Widget build(BuildContext context) => MenuAnchor(
    controller: controller,
    style: styleFor(
      Theme.of(context).colorScheme,
      CitusTokens.of(context),
      minWidth: minWidth,
    ),
    alignmentOffset: const Offset(0, CitusTokens.popoverPadding),
    onOpen: onOpen,
    onClose: onClose,
    menuChildren: items,
    builder: (context, controller, _) => builder(context, controller),
  );
}

/// Opens or closes a menu.
extension CitusMenuToggle on MenuController {
  void toggleOpen() => isOpen ? close() : open();
}

/// A "more" menu: a ghost icon button (three dots unless [icon]) that
/// opens [items].
final class CitusMenuButton extends StatelessWidget {
  const CitusMenuButton({
    super.key,
    required this.items,
    this.icon = AppIcons.more,
    this.tooltip = 'More',
    this.size = CitusSize.md,
    this.enabled = true,
  });

  final List<Widget> items;
  final IconData icon;
  final String tooltip;
  final CitusSize size;
  final bool enabled;

  @override
  Widget build(BuildContext context) => CitusMenu(
    items: items,
    builder: (context, controller) => CitusButton.icon(
      icon: icon,
      tooltip: tooltip,
      size: size,
      onPressed: enabled ? () => controller.toggleOpen() : null,
    ),
  );
}

/// One choice in a [CitusMenu]: 8 by 12dp of padding, rounded 6dp, a
/// wash under the pointer or the keyboard's focus. An [icon] before the
/// label, a check after it when [checked], a [shortcut] hint at the
/// end; [destructive] ones in the error colour.
final class CitusMenuItem extends StatelessWidget {
  const CitusMenuItem({
    super.key,
    required this.child,
    required this.onSelected,
    this.icon,
    this.checked,
    this.description,
    this.shortcut,
    this.destructive = false,
    this.autofocus = false,
    this.closeOnSelect = true,
  });

  /// The label (usually a [Text]).
  final Widget child;

  /// Picks this item; null shows it disabled.
  final VoidCallback? onSelected;
  final IconData? icon;

  /// Whether this is the current choice (a check mark), or null where the
  /// item is not a choice (an action).
  final bool? checked;

  /// A second, muted line under the label.
  final String? description;

  /// A keyboard hint at the end, as "Ctrl+K" (shown, not bound).
  final String? shortcut;
  final bool destructive;
  final bool autofocus;
  final bool closeOnSelect;

  /// The style of an item: also the theme's default for Material's menu
  /// items.
  static ButtonStyle styleFor(
    ColorScheme colors,
    TextTheme text,
    CitusTokens tokens, {
    bool destructive = false,
  }) {
    final foreground = destructive ? colors.error : tokens.popoverForeground;
    final iconColor = destructive ? colors.error : tokens.mutedForeground;
    return ButtonStyle(
      minimumSize: WidgetStatePropertyAll(Size(0, tokens.itemHeight)),
      padding: const WidgetStatePropertyAll(CitusTokens.itemPadding),
      shape: const WidgetStatePropertyAll(
        RoundedRectangleBorder(
          borderRadius: BorderRadius.all(
            Radius.circular(CitusTokens.radiusItem),
          ),
        ),
      ),
      backgroundColor: const WidgetStatePropertyAll(Colors.transparent),
      foregroundColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.disabled)
            ? foreground.withValues(alpha: 0.45)
            : foreground,
      ),
      iconColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.disabled)
            ? iconColor.withValues(alpha: 0.45)
            : iconColor,
      ),
      iconSize: WidgetStatePropertyAll(tokens.iconSize()),
      overlayColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.pressed)) return tokens.pressed;
        if (states.contains(WidgetState.hovered) ||
            states.contains(WidgetState.focused)) {
          return tokens.hover;
        }
        return Colors.transparent;
      }),
      textStyle: WidgetStatePropertyAll(text.bodyMedium),
      visualDensity: VisualDensity.standard,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      splashFactory: NoSplash.splashFactory,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = CitusTokens.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: tokens.mutedForeground,
    );
    final trailing = [
      if (shortcut case final shortcut?) Text(shortcut, style: muted),
      if (checked == true)
        Icon(
          AppIcons.done,
          size: tokens.iconSize(),
          color: destructive ? theme.colorScheme.error : null,
        )
      else if (checked == false)
        SizedBox.square(dimension: tokens.iconSize()),
    ];
    return MenuItemButton(
      style: styleFor(
        theme.colorScheme,
        theme.textTheme,
        tokens,
        destructive: destructive,
      ),
      onPressed: onSelected,
      autofocus: autofocus,
      closeOnActivate: closeOnSelect,
      leadingIcon: icon == null ? null : Icon(icon),
      trailingIcon: trailing.isEmpty
          ? null
          : Padding(
              padding: const EdgeInsets.only(left: CitusTokens.iconGap * 2),
              child: Row(mainAxisSize: MainAxisSize.min, children: trailing),
            ),
      child: description == null
          ? child
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                child,
                Text(description!, style: muted),
              ],
            ),
    );
  }
}

/// A hairline between groups of a [CitusMenu]'s items.
final class CitusMenuSeparator extends StatelessWidget {
  const CitusMenuSeparator({super.key});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: CitusTokens.popoverPadding),
    child: Divider(height: 1, color: CitusTokens.of(context).border),
  );
}

/// A small muted heading over a group of a [CitusMenu]'s items.
final class CitusMenuLabel extends StatelessWidget {
  const CitusMenuLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
    child: Text(
      text,
      style: Theme.of(context).textTheme.labelMedium?.copyWith(
        color: CitusTokens.of(context).mutedForeground,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}

/// The panel of a popover that is not a [CitusMenu] (suggestions under a
/// field): the menu's surface, hairline, corners, shadow and padding.
final class CitusPopover extends StatelessWidget {
  const CitusPopover({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final tokens = CitusTokens.of(context);
    const radius = BorderRadius.all(Radius.circular(CitusTokens.radiusPopover));
    return DecoratedBox(
      decoration: BoxDecoration(borderRadius: radius, boxShadow: tokens.shadow),
      child: Material(
        color: tokens.popover,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: tokens.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.all(CitusTokens.popoverPadding),
          child: child,
        ),
      ),
    );
  }
}
