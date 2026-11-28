// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';

import 'ui_tokens.dart';

/// A ring around [child] while something in it has keyboard focus: 2px
/// in the theme's ring colour (primary, faded), 2px clear of its edge,
/// following its [radius]. Only for the keyboard (Tab, arrows): a tap or
/// a click leaves no ring, unless [always] (text fields, where the ring
/// says where typing goes).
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
  bool _keyboard = _isKeyboard;

  static bool get _isKeyboard =>
      FocusManager.instance.highlightMode == FocusHighlightMode.traditional;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addHighlightModeListener(_modeChanged);
  }

  @override
  void dispose() {
    FocusManager.instance.removeHighlightModeListener(_modeChanged);
    super.dispose();
  }

  void _modeChanged(FocusHighlightMode mode) {
    final keyboard = mode == FocusHighlightMode.traditional;
    if (keyboard != _keyboard && mounted) setState(() => _keyboard = keyboard);
  }

  @override
  Widget build(BuildContext context) {
    final shown = _focused && (_keyboard || widget.always);
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      includeSemantics: false,
      onFocusChange: (focused) {
        if (focused != _focused) setState(() => _focused = focused);
      },
      child: CustomPaint(
        foregroundPainter: shown
            ? _RingPainter(
                color: CitusTokens.of(context).ring,
                radius: widget.radius,
              )
            : null,
        child: widget.child,
      ),
    );
  }
}

final class _RingPainter extends CustomPainter {
  const _RingPainter({required this.color, required this.radius});

  final Color color;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    const inset = CitusTokens.ringOffset + CitusTokens.ringWidth / 2;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        (Offset.zero & size).inflate(inset),
        Radius.circular(radius + inset),
      ),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = CitusTokens.ringWidth
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.color != color || old.radius != radius;
}
