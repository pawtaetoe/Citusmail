// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

import '../../theme/app_icons.dart';
import '../../theme/citusmail_theme.dart';
import 'button.dart';
import 'focus_ring.dart';
import 'ui_tokens.dart';

/// A popover menu under whatever [builder] makes (its trigger): a
/// bordered panel with a soft shadow and 4dp of padding around its
/// [items] ([CitusMenuItem], [CitusMenuSeparator], [CitusMenuLabel]).
/// It springs open from the trigger, flips above it when there is no
/// room below, and scrolls when taller than the window.
///
/// The keyboard works as in any menu: arrows move, Enter picks, Escape
/// closes and gives focus back to the trigger. A tap outside closes it.
final class CitusMenu extends StatefulWidget {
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

  /// Whether an open menu has the keyboard: keys are then not for what is
  /// behind it.
  static bool get hasKeyboard =>
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorStateOfType<_CitusMenuState>()
          ?._panelScope
          .hasFocus ??
      false;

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
  State<CitusMenu> createState() => _CitusMenuState();
}

final class _CitusMenuState extends State<CitusMenu>
    with SingleTickerProviderStateMixin {
  late final _progress = AnimationController(vsync: this);
  final _panelScope = FocusScopeNode(debugLabel: 'CitusMenu panel');
  MenuController? _ownController;
  FocusNode? _returnFocus;
  bool _closing = false;

  MenuController get _controller =>
      widget.controller ?? (_ownController ??= MenuController());

  @override
  void dispose() {
    _progress.dispose();
    _panelScope.dispose();
    super.dispose();
  }

  void _handleOpenRequested(Offset? position, VoidCallback showOverlay) {
    _HeldKey.spend();
    _returnFocus = FocusManager.instance.primaryFocus;
    setState(() => _closing = false);
    showOverlay();
    // Focus moves into the panel, so Escape and arrows work after a tap.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      FocusManager.instance.applyFocusChangesIfNeeded();
      if (mounted && !_panelScope.hasFocus) _panelScope.requestFocus();
    });
    if (CitusMotion.reduced(context)) {
      _progress.animateTo(1, duration: CitusMotion.short);
    } else {
      _progress.animateWith(
        SpringSimulation(
          CitusMotion.popoverSpring,
          _progress.value,
          1,
          _progress.velocity,
        ),
      );
    }
  }

  void _handleCloseRequested(VoidCallback hideOverlay) {
    if (_panelScope.hasFocus) _returnFocus?.requestFocus();
    _returnFocus = null;
    setState(() => _closing = true);
    // A reopen meanwhile cancels this, and the future never completes.
    _progress
        .animateBack(0, duration: CitusMotion.press, curve: Curves.easeIn)
        .then((_) {
          if (!mounted) return;
          setState(() => _closing = false);
          hideOverlay();
        });
  }

  Widget _panel(BuildContext context, RawMenuOverlayInfo info) => Flow(
    delegate: _MenuLayout(
      progress: _progress,
      anchor: info.anchorRect,
      position: info.position,
      safe: MediaQuery.paddingOf(context),
      textDirection: Directionality.of(context),
      reduced: CitusMotion.reduced(context),
    ),
    children: [
      TapRegion(
        groupId: info.tapRegionGroupId,
        onTapOutside: (_) => _controller.close(),
        child: IgnorePointer(
          ignoring: _closing,
          child: ExcludeFocus(
            excluding: _closing,
            // Outside the scope: on opening, the scope itself has focus.
            child: Actions(
              actions: {
                DismissIntent: DismissMenuAction(controller: _controller),
              },
              child: Shortcuts(
                shortcuts: const {
                  SingleActivator(LogicalKeyboardKey.escape): DismissIntent(),
                  // Before the mail window's Enter, which opens a message.
                  SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
                  SingleActivator(LogicalKeyboardKey.numpadEnter):
                      ActivateIntent(),
                  SingleActivator(LogicalKeyboardKey.arrowDown):
                      DirectionalFocusIntent(TraversalDirection.down),
                  SingleActivator(LogicalKeyboardKey.arrowUp):
                      DirectionalFocusIntent(TraversalDirection.up),
                },
                child: FocusScope(
                  node: _panelScope,
                  skipTraversal: true,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minWidth: widget.minWidth ?? 160,
                    ),
                    child: IntrinsicWidth(
                      child: CitusPopover(
                        child: SingleChildScrollView(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            mainAxisSize: MainAxisSize.min,
                            children: widget.items,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) => RawMenuAnchor(
    controller: _controller,
    onOpen: widget.onOpen,
    onClose: widget.onClose,
    onOpenRequested: _handleOpenRequested,
    onCloseRequested: _handleCloseRequested,
    overlayBuilder: _panel,
    builder: (context, controller, _) => widget.builder(context, controller),
  );
}

/// Places a menu's panel by its trigger and plays its entrance: below
/// the trigger (or [position] in it), above when it fits better there,
/// kept 8dp inside the window's safe area.
final class _MenuLayout extends FlowDelegate {
  _MenuLayout({
    required this.progress,
    required this.anchor,
    required this.position,
    required this.safe,
    required this.textDirection,
    required this.reduced,
  }) : super(repaint: progress);

  static const _margin = 8.0;

  // How far the panel slides in, along its opening direction.
  static const _slide = 6.0;

  final Animation<double> progress;
  final Rect anchor;
  final Offset? position;
  final EdgeInsets safe;
  final TextDirection textDirection;
  final bool reduced;

  EdgeInsets get _inset => safe + const EdgeInsets.all(_margin);

  @override
  BoxConstraints getConstraintsForChild(int i, BoxConstraints constraints) =>
      BoxConstraints.loose(_inset.deflateSize(constraints.biggest));

  @override
  void paintChildren(FlowPaintingContext context) {
    final panel = context.getChildSize(0)!;
    final area = _inset.deflateRect(Offset.zero & context.size);
    final at = position;
    // A point (a right-click) opens at that point, else under the trigger.
    final trigger = at == null
        ? anchor
        : Rect.fromLTWH(anchor.left + at.dx, anchor.top + at.dy, 0, 0);
    final gap = at == null ? CitusTokens.popoverPadding : 0.0;
    final below = area.bottom - trigger.bottom - gap;
    final above = trigger.top - gap - area.top;
    final flip = panel.height > below && above > below;
    final rtl = textDirection == TextDirection.rtl;
    // Under a trigger it lines up with the trigger's start edge, or its
    // end edge when it would run out of the window on that side.
    final overflows = rtl
        ? trigger.right - panel.width < area.left
        : trigger.left + panel.width > area.right;
    final alignRight = at == null && rtl != overflows;
    final left = alignRight ? trigger.right - panel.width : trigger.left;
    final x = clampDouble(
      left,
      area.left,
      math.max(area.left, area.right - panel.width),
    );
    final y = clampDouble(
      flip ? trigger.top - gap - panel.height : trigger.bottom + gap,
      area.top,
      math.max(area.top, area.bottom - panel.height),
    );

    final t = progress.value;
    final transform = Matrix4.identity()..translateByDouble(x, y, 0, 1);
    if (!reduced) {
      // Grows from the edge nearest the trigger.
      final originX = alignRight ? panel.width : 0.0;
      final originY = flip ? panel.height : 0.0;
      final offset = (1 - t) * _slide * (flip ? 1 : -1);
      final scale = 0.95 + 0.05 * t;
      transform
        ..translateByDouble(originX, originY + offset, 0, 1)
        ..scaleByDouble(scale, scale, 1, 1)
        ..translateByDouble(-originX, -originY, 0, 1);
    }
    final opacity = reduced ? t : (t * 2).clamp(0.0, 1.0);
    context.paintChild(0, transform: transform, opacity: opacity);
  }

  @override
  bool shouldRelayout(_MenuLayout old) => safe != old.safe;

  @override
  bool shouldRepaint(_MenuLayout old) =>
      progress != old.progress ||
      anchor != old.anchor ||
      position != old.position ||
      safe != old.safe ||
      textDirection != old.textDirection ||
      reduced != old.reduced;
}

/// One action per press in menus: once a held Enter or Space opened a menu
/// or picked an item, its repeats do nothing, wherever the focus went.
abstract final class _HeldKey {
  static final _keys = {
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
    LogicalKeyboardKey.space,
  };

  /// The key whose repeats are dropped, until it is let go.
  static LogicalKeyboardKey? _spent;

  /// Call as a menu opens or an item is picked.
  static void spend() {
    final held = HardwareKeyboard.instance.logicalKeysPressed
        .where(_keys.contains)
        .firstOrNull;
    if (held == null) return;
    if (_spent == null) {
      FocusManager.instance.addEarlyKeyEventHandler(_onKey);
    }
    _spent = held;
  }

  static KeyEventResult _onKey(KeyEvent event) {
    if (event.logicalKey != _spent) return KeyEventResult.ignored;
    if (event is KeyRepeatEvent) return KeyEventResult.handled;
    _spent = null;
    FocusManager.instance.removeEarlyKeyEventHandler(_onKey);
    return KeyEventResult.ignored;
  }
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
      iconSize: const WidgetStatePropertyAll(CitusTokens.iconSize),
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
      // The wash alone is too faint to find the keyboard by.
      backgroundBuilder: (context, states, child) =>
          CitusEdgeRing(radius: CitusTokens.radiusItem, child: child!),
    );
  }

  // Closes first, so focus is back on the trigger when the choice runs.
  void _select(BuildContext context) {
    _HeldKey.spend();
    if (closeOnSelect) {
      MenuController.maybeOf(context)?.close();
      FocusManager.instance.applyFocusChangesIfNeeded();
    }
    onSelected?.call();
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
          size: CitusTokens.iconSize,
          color: destructive ? theme.colorScheme.error : null,
        )
      else if (checked == false)
        const SizedBox.square(dimension: CitusTokens.iconSize),
    ];
    return MenuItemButton(
      style: styleFor(
        theme.colorScheme,
        theme.textTheme,
        tokens,
        destructive: destructive,
      ),
      onPressed: onSelected == null ? null : () => _select(context),
      autofocus: autofocus,
      // Only works under Material's MenuAnchor; [_select] closes instead.
      closeOnActivate: false,
      // Long labels wrap at large text.
      overflowAxis: Axis.vertical,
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
          // Over the sidebar too, a popover has the theme's ring.
          child: CitusRingColor(color: null, child: child),
        ),
      ),
    );
  }
}
