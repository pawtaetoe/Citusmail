// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import 'ui_tokens.dart';

/// A keyboard focus ring around [child], following its [radius].
/// [always]: also after a tap or click (text fields).
final class CitusFocusRing extends StatefulWidget {
  const CitusFocusRing({
    super.key,
    required this.child,
    this.radius = CitusTokens.radiusControl,
    this.always = false,
  });

  final Widget child;

  /// The corner radius of [child]; the ring's is this plus its offset.
  final double radius;

  /// Shows the ring for any focus, not only the keyboard's.
  final bool always;

  @override
  State<CitusFocusRing> createState() => _CitusFocusRingState();
}

final class _CitusFocusRingState extends State<CitusFocusRing> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    includeSemantics: false,
    onFocusChange: (focused) {
      if (focused != _focused) setState(() => _focused = focused);
    },
    child: _Ring(
      shown: _focused,
      always: widget.always,
      radius: widget.radius,
      inset: -(CitusTokens.ringOffset + CitusTokens.ringWidth),
      child: widget.child,
    ),
  );
}

/// A ring inside a row's edge. Goes under the control's own focus node.
final class CitusEdgeRing extends StatelessWidget {
  const CitusEdgeRing({
    super.key,
    required this.child,
    this.radius = CitusTokens.radiusControl,
  }) : color = null,
       _inset = false;

  // For filled or bordered controls; [color] defaults to the text's.
  const CitusEdgeRing.inset({
    super.key,
    required this.child,
    this.radius = CitusTokens.radiusControl,
    this.color,
  }) : _inset = true;

  final Widget child;
  final double radius;
  final Color? color;
  final bool _inset;

  /// For Material's own buttons (dialogs, pickers, notices).
  static Widget forButton(
    BuildContext context,
    Set<WidgetState> states,
    Widget? child,
  ) => CitusEdgeRing.inset(child: child!);

  /// For a button that has its ring already.
  static Widget none(
    BuildContext context,
    Set<WidgetState> states,
    Widget? child,
  ) => child!;

  @override
  Widget build(BuildContext context) => _Ring(
    shown: Focus.maybeOf(context)?.hasPrimaryFocus ?? false,
    radius: radius,
    inset: _inset ? CitusTokens.ringOffset : 0,
    color: _inset ? color ?? DefaultTextStyle.of(context).style.color : null,
    child: child,
  );
}

/// Rings the focused [ListTile] under [child]; tiles can't be themed one.
final class CitusRowRing extends StatefulWidget {
  const CitusRowRing({super.key, required this.child});

  final Widget child;

  @override
  State<CitusRowRing> createState() => _CitusRowRingState();
}

typedef _RowBox = ({Rect row, Rect clip, Color color});

final class _CitusRowRingState extends State<CitusRowRing> {
  final _box = ValueNotifier<_RowBox?>(null);
  bool _waiting = false;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_track);
    _LastInput.instance.addListener(_track);
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_track);
    _LastInput.instance.removeListener(_track);
    _box.dispose();
    super.dispose();
  }

  void _track() {
    _follow();
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  // Measures after the next frame's layout.
  void _follow() {
    if (_waiting) return;
    _waiting = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _waiting = false;
      if (!mounted) return;
      _box.value = _measure();
      // A shown ring moves with its row; this schedules no frames.
      if (_box.value != null) _follow();
    });
  }

  _RowBox? _measure() {
    if (!_LastInput.instance.value) return null;
    final tile = _focusedTile();
    final row = tile?.findRenderObject();
    final here = context.findRenderObject();
    if (tile == null || row is! RenderBox || here is! RenderBox) return null;
    if (!row.attached || !row.hasSize) return null;
    Rect inHere(RenderBox box) => MatrixUtils.transformRect(
      box.getTransformTo(here),
      Offset.zero & box.size,
    );
    // Cut off where its lists cut the row off.
    var clip = Offset.zero & here.size;
    for (
      var view = RenderAbstractViewport.maybeOf(row.parent);
      view != null;
      view = RenderAbstractViewport.maybeOf(view.parent)
    ) {
      if (view case final RenderBox box) clip = clip.intersect(inHere(box));
    }
    final ring = tile.getInheritedWidgetOfExactType<CitusRingColor>()?.color;
    return (
      row: inHere(row),
      clip: clip,
      color: ring ?? CitusTokens.of(tile).ring,
    );
  }

  // The tile whose own ink has the focus, not a button inside it.
  Element? _focusedTile() {
    final focused = FocusManager.instance.primaryFocus?.context;
    if (focused == null || !focused.mounted) return null;
    Element? tile;
    var inInk = false;
    focused.visitAncestorElements((element) {
      if (inInk) {
        if (element.widget is ListTile) tile = element;
        return false;
      }
      inInk = element.widget is InkWell;
      return true;
    });
    return tile;
  }

  @override
  Widget build(BuildContext context) => CustomPaint(
    foregroundPainter: _RowRingPainter(_box),
    child: widget.child,
  );
}

final class _RowRingPainter extends CustomPainter {
  _RowRingPainter(this.box) : super(repaint: box);

  final ValueNotifier<_RowBox?> box;

  @override
  void paint(Canvas canvas, Size size) {
    final shown = box.value;
    if (shown == null) return;
    canvas
      ..save()
      ..clipRect(shown.clip)
      ..translate(shown.row.left, shown.row.top);
    _RingPainter(
      color: shown.color,
      radius: CitusTokens.radiusControl,
      inset: 0,
    ).paint(canvas, shown.row.size);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_RowRingPainter old) => old.box != box;
}

/// Ring colour for a surface (dark sidebar); null restores the theme's.
final class CitusRingColor extends InheritedWidget {
  const CitusRingColor({super.key, required this.color, required super.child});

  final Color? color;

  static Color of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<CitusRingColor>()?.color ??
      CitusTokens.of(context).ring;

  @override
  bool updateShouldNotify(CitusRingColor old) => old.color != color;
}

/// Whether focus rings are showing (they hide after a click or a tap).
abstract final class KeyboardRing {
  /// As it was before the key being handled, which itself shows them.
  static bool get shownBeforeKey => _LastInput.instance.beforeKey;
}

// Whether the last input was a key.
// - Flutter's highlight mode counts a mouse as a keyboard.
// - Listens only while a ring is mounted.
final class _LastInput extends ValueNotifier<bool> {
  _LastInput._() : super(true);

  static final instance = _LastInput._();

  @override
  void addListener(VoidCallback listener) {
    if (!hasListeners) {
      value =
          FocusManager.instance.highlightMode == FocusHighlightMode.traditional;
      HardwareKeyboard.instance.addHandler(_key);
      GestureBinding.instance.pointerRouter.addGlobalRoute(_pointer);
    }
    super.addListener(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (hasListeners) return;
    HardwareKeyboard.instance.removeHandler(_key);
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_pointer);
  }

  // As it was before the last key.
  bool beforeKey = false;

  // Shift alone starts a shortcut or a Shift-click: not yet a key.
  static final _modifiers = {
    LogicalKeyboardKey.shiftLeft,
    LogicalKeyboardKey.shiftRight,
    LogicalKeyboardKey.controlLeft,
    LogicalKeyboardKey.controlRight,
    LogicalKeyboardKey.altLeft,
    LogicalKeyboardKey.altRight,
    LogicalKeyboardKey.altGraph,
    LogicalKeyboardKey.metaLeft,
    LogicalKeyboardKey.metaRight,
  };

  bool _key(KeyEvent event) {
    if (event is KeyDownEvent && !_modifiers.contains(event.logicalKey)) {
      beforeKey = value;
      value = true;
    }
    return false;
  }

  void _pointer(PointerEvent event) {
    if (event is PointerDownEvent) value = false;
  }
}

// Paints the ring [inset] from the child's edge (negative: outside it).
final class _Ring extends StatelessWidget {
  const _Ring({
    required this.shown,
    required this.radius,
    required this.inset,
    required this.child,
    this.always = false,
    this.color,
  });

  final bool shown;
  final bool always;
  final double radius;
  final double inset;
  final Color? color;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final ring = color ?? CitusRingColor.of(context);
    return ValueListenableBuilder(
      valueListenable: _LastInput.instance,
      child: child,
      builder: (context, keyboard, child) => CustomPaint(
        foregroundPainter: shown && (keyboard || always)
            ? _RingPainter(color: ring, radius: radius, inset: inset)
            : null,
        child: child,
      ),
    );
  }
}

final class _RingPainter extends CustomPainter {
  const _RingPainter({
    required this.color,
    required this.radius,
    required this.inset,
  });

  final Color color;
  final double radius;
  final double inset;

  @override
  void paint(Canvas canvas, Size size) {
    const half = CitusTokens.ringWidth / 2;
    final centre = inset + half;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        (Offset.zero & size).deflate(centre),
        Radius.circular(radius - centre),
      ),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = CitusTokens.ringWidth
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.color != color || old.radius != radius || old.inset != inset;
}
