// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../theme/app_icons.dart';
import '../../theme/citusmail_theme.dart';
import 'focus_ring.dart';
import 'menu.dart';
import 'ui_tokens.dart';

/// One choice of a [CitusSelect].
@immutable
final class CitusSelectOption<T> {
  const CitusSelectOption(
    this.value,
    this.label, {
    this.icon,
    this.description,
    this.enabled = true,
  });

  final T value;
  final String label;
  final IconData? icon;

  /// A second, muted line in the menu (not on the trigger).
  final String? description;
  final bool enabled;
}

/// How a select's trigger looks.
enum CitusSelectVariant {
  /// A bordered box, like a text field: in forms and settings rows.
  outline,

  /// No border until hovered: in toolbars and lines of text, where the
  /// box would be noise.
  ghost,

  /// The box of a text field, its [CitusSelect.label] floating in the
  /// border as the fields' labels do: in a form of such fields.
  field,
}

/// Picks one of [options]: a trigger showing the current one, with a
/// chevron, and a [CitusMenu] of the options under it, the current one
/// checked. With a [label] the label sits above the trigger (a form);
/// without, the trigger stands alone (inline). [icon] leads the trigger;
/// a null [onChanged] disables it.
///
/// The keyboard: Tab to the trigger; Enter, Space or Down opens it (the
/// current option focused); arrows move, Enter picks, Escape closes.
/// [actions] add items after the options, below a separator ("Manage
/// sign-offs…").
final class CitusSelect<T> extends StatefulWidget {
  const CitusSelect({
    super.key,
    required this.value,
    required this.options,
    required this.onChanged,
    this.label,
    this.hint,
    this.icon,
    this.variant = CitusSelectVariant.outline,
    this.size = CitusSize.md,
    this.expand = false,
    this.tooltip,
    this.valueLabel,
    this.actions = const [],
    this.controller,
    this.triggerKey,
  });

  final T? value;
  final List<CitusSelectOption<T>> options;
  final ValueChanged<T>? onChanged;

  /// A label above the trigger (also its name for screen readers).
  final String? label;

  /// Shown, muted, while nothing is chosen.
  final String? hint;
  final IconData? icon;
  final CitusSelectVariant variant;
  final CitusSize size;

  /// Takes the full width it is given (the label of the option inside
  /// is cut short if need be).
  final bool expand;
  final String? tooltip;

  /// What the trigger says instead of the current option's label.
  final String? valueLabel;

  /// Items after the options (see [CitusMenuItem]).
  final List<Widget> actions;

  /// Opens and closes the menu from elsewhere.
  final MenuController? controller;

  /// A key for the trigger (tests tap it).
  final Key? triggerKey;

  @override
  State<CitusSelect<T>> createState() => _CitusSelectState<T>();
}

final class _CitusSelectState<T> extends State<CitusSelect<T>> {
  final _trigger = GlobalKey();
  MenuController? _ownController;
  double? _width;

  /// Opened from the keyboard: the current option takes focus.
  bool _fromKeyboard = false;

  MenuController get _controller =>
      widget.controller ?? (_ownController ??= MenuController());

  void _open() {
    final box = _trigger.currentContext?.findRenderObject() as RenderBox?;
    setState(() {
      _width = box?.size.width;
      _fromKeyboard =
          FocusManager.instance.highlightMode == FocusHighlightMode.traditional;
    });
    _controller.open();
  }

  void _toggle() => _controller.isOpen ? _controller.close() : _open();

  /// [CitusSelectVariant.field]: [trigger] in a text field's box, the
  /// label floating in its border; the whole box opens the menu.
  Widget _field(
    BuildContext context,
    MenuController controller,
    CitusSelectOption<T>? current,
    Widget trigger,
  ) {
    if (widget.variant != CitusSelectVariant.field) return trigger;
    final enabled = widget.onChanged != null;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: enabled ? _toggle : null,
      child: InputDecorator(
        isFocused: controller.isOpen,
        isEmpty: current == null && widget.valueLabel == null,
        decoration: InputDecoration(
          labelText: widget.label,
          enabled: enabled,
          contentPadding: const EdgeInsets.fromLTRB(
            12,
            CitusSpace.m,
            CitusSpace.s,
            CitusSpace.m,
          ),
        ).applyDefaults(Theme.of(context).inputDecorationTheme),
        child: trigger,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onChanged != null;
    final current = widget.options
        .where((o) => o.value == widget.value)
        .firstOrNull;
    final focusIndex = current == null ? 0 : widget.options.indexOf(current);
    final menu = CitusMenu(
      controller: _controller,
      minWidth: _width,
      items: [
        for (final (i, o) in widget.options.indexed)
          CitusMenuItem(
            icon: o.icon,
            description: o.description,
            checked: o.value == widget.value,
            autofocus: _fromKeyboard && i == focusIndex,
            onSelected: o.enabled
                ? () => widget.onChanged?.call(o.value)
                : null,
            child: Text(o.label),
          ),
        if (widget.actions.isNotEmpty) ...[
          const CitusMenuSeparator(),
          ...widget.actions,
        ],
      ],
      builder: (context, controller) => CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.arrowDown): () {
            if (enabled && !controller.isOpen) _open();
          },
        },
        child: _field(
          context,
          controller,
          current,
          CitusSelectTrigger(
            key: _trigger,
            buttonKey: widget.triggerKey,
            label: widget.valueLabel ?? current?.label,
            hint: widget.hint,
            icon: widget.icon ?? current?.icon,
            variant: widget.variant,
            size: widget.size,
            expand: widget.expand,
            tooltip: widget.tooltip,
            semanticLabel: widget.label,
            open: controller.isOpen,
            onPressed: enabled ? _toggle : null,
          ),
        ),
      ),
    );
    final label = widget.label;
    if (label == null || widget.variant == CitusSelectVariant.field) {
      return menu;
    }
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        ExcludeSemantics(
          child: Text(
            label,
            style: theme.textTheme.labelLarge?.copyWith(
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
        const SizedBox(height: 6),
        if (widget.expand)
          menu
        else
          Align(alignment: Alignment.centerLeft, child: menu),
      ],
    );
  }
}

/// The face of a select: what is chosen, and a chevron. [CitusSelect]
/// uses it; so can a menu whose items are actions as much as choices,
/// so it looks the same as a select.
final class CitusSelectTrigger extends StatelessWidget {
  const CitusSelectTrigger({
    super.key,
    required this.label,
    required this.onPressed,
    this.hint,
    this.icon,
    this.variant = CitusSelectVariant.outline,
    this.size = CitusSize.md,
    this.expand = false,
    this.open = false,
    this.tooltip,
    this.semanticLabel,
    this.buttonKey,
  });

  final String? label;
  final String? hint;
  final IconData? icon;
  final VoidCallback? onPressed;
  final CitusSelectVariant variant;
  final CitusSize size;
  final bool expand;

  /// Its menu is open (the trigger stays washed).
  final bool open;
  final String? tooltip;
  final String? semanticLabel;
  final Key? buttonKey;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final tokens = CitusTokens.of(context);
    final outline = variant == CitusSelectVariant.outline;
    final field = variant == CitusSelectVariant.field;
    final enabled = onPressed != null;
    final text = size == CitusSize.sm
        ? theme.textTheme.bodyMedium
        : theme.textTheme.bodyMedium;
    final faded = enabled ? 1.0 : 0.5;
    final iconSize = tokens.iconSize(size);
    final style = ButtonStyle(
      minimumSize: WidgetStatePropertyAll(
        Size(0, field ? 0 : tokens.height(size)),
      ),
      padding: WidgetStatePropertyAll(
        field
            ? EdgeInsets.zero
            : EdgeInsets.only(
                left: size == CitusSize.sm ? 10 : 12,
                right: size == CitusSize.sm ? 6 : 8,
              ),
      ),
      shape: const WidgetStatePropertyAll(
        RoundedRectangleBorder(
          borderRadius: BorderRadius.all(
            Radius.circular(CitusTokens.radiusControl),
          ),
        ),
      ),
      side: WidgetStatePropertyAll(
        outline
            ? BorderSide(color: enabled ? tokens.input : tokens.border)
            : BorderSide.none,
      ),
      backgroundColor: WidgetStatePropertyAll(
        field
            ? Colors.transparent
            : open
            ? tokens.hover
            : outline
            ? (theme.brightness == Brightness.light
                  ? colors.surfaceContainerLowest
                  : Colors.transparent)
            : Colors.transparent,
      ),
      foregroundColor: WidgetStatePropertyAll(
        colors.onSurface.withValues(alpha: faded),
      ),
      overlayColor: WidgetStateProperty.resolveWith((states) {
        if (field) return Colors.transparent;
        if (states.contains(WidgetState.pressed)) return tokens.pressed;
        if (states.contains(WidgetState.hovered)) return tokens.hover;
        return Colors.transparent;
      }),
      textStyle: WidgetStatePropertyAll(text),
      visualDensity: VisualDensity.standard,
      tapTargetSize: field
          ? MaterialTapTargetSize.shrinkWrap
          : tokens.tapTargetSize,
      splashFactory: tokens.dense ? NoSplash.splashFactory : null,
      animationDuration: CitusMotion.of(context, CitusMotion.short),
      backgroundBuilder: CitusEdgeRing.none,
    );
    final shown = label ?? hint ?? '';
    final row = Row(
      mainAxisSize: expand || field ? MainAxisSize.max : MainAxisSize.min,
      children: [
        if (icon != null) ...[
          Icon(
            icon,
            size: iconSize,
            color: tokens.mutedForeground.withValues(alpha: faded),
          ),
          const SizedBox(width: CitusTokens.iconGap),
        ],
        Flexible(
          fit: expand || field ? FlexFit.tight : FlexFit.loose,
          child: Text(
            shown,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: label == null
                ? TextStyle(color: tokens.mutedForeground)
                : null,
          ),
        ),
        const SizedBox(width: CitusTokens.iconGap - 2),
        Icon(
          AppIcons.expand,
          size: iconSize + 2,
          color: tokens.mutedForeground.withValues(alpha: faded),
        ),
      ],
    );
    Widget button = Semantics(
      label: semanticLabel,
      expanded: open,
      child: TextButton(
        key: buttonKey,
        style: style,
        clipBehavior: Clip.none,
        onPressed: onPressed,
        child: row,
      ),
    );
    button = CitusFocusRing(child: button);
    return tooltip == null ? button : Tooltip(message: tooltip, child: button);
  }
}
