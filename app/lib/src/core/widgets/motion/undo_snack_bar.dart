// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../theme/citusmail_theme.dart';

extension ShowNotice on ScaffoldMessengerState {
  /// Shows a plain notice in place of the one on screen and any waiting.
  ///
  /// It goes away by itself, also with an [action].
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason> showNotice(
    String text, {
    SnackBarAction? action,
  }) {
    clearSnackBars();
    return showSnackBar(
      SnackBar(content: Text(text), action: action, persist: false),
    );
  }
}

extension ShowUndo on ScaffoldMessengerState {
  /// Shows [undoSnackBar] in place of the notice on screen and any
  /// waiting: behind one, Undo would come after its time.
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason> showUndo({
    required Widget content,
    required VoidCallback onUndo,
    Duration? limit,
  }) {
    clearSnackBars();
    return showSnackBar(
      undoSnackBar(context, content: content, onUndo: onUndo, limit: limit),
    );
  }
}

/// How long an Undo that can't wait for ever is offered: [usual], or a
/// minute for assistive technology, which needs longer to reach it.
Duration undoTime(
  BuildContext context, {
  Duration usual = const Duration(seconds: 4),
}) => MediaQuery.accessibleNavigationOf(context)
    ? const Duration(minutes: 1)
    : usual;

/// A notice with Undo, and a small ring beside Undo that empties as its
/// time runs out: 4 seconds, or [limit] when Undo stops working then.
///
/// For assistive technology, without a [limit], it stays until dismissed
/// (the theme gives every notice a Close button).
SnackBar undoSnackBar(
  BuildContext context, {
  required Widget content,
  required VoidCallback onUndo,
  Duration? limit,
}) {
  final stays = limit == null && MediaQuery.accessibleNavigationOf(context);
  final duration = limit ?? const Duration(seconds: 4);
  final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
  return SnackBar(
    // Flutter sizes "Undo" unscaled: large text moves it down sooner.
    actionOverflowThreshold: 0.25 / math.max(1, scale),
    content: Row(
      children: [
        Expanded(child: content),
        if (!stays) ...[
          const SizedBox(width: CitusSpace.m),
          CountdownRing(duration: duration),
        ],
      ],
    ),
    duration: duration,
    persist: stays,
    action: SnackBarAction(label: 'Undo', onPressed: onUndo),
  );
}

/// A ring that empties over [duration]: how long Undo is still there.
///
/// Moved by a timer, not a ticker: it is information, not decoration, so
/// it does not keep the frame clock running (or tests waiting for it to
/// settle). Steps once a second when the system asks for less motion.
final class CountdownRing extends StatefulWidget {
  const CountdownRing({super.key, required this.duration, this.size = 16});

  final Duration duration;
  final double size;

  @override
  State<CountdownRing> createState() => _CountdownRingState();
}

final class _CountdownRingState extends State<CountdownRing> {
  Timer? _timer;
  Duration _elapsed = Duration.zero;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _timer?.cancel();
    final step = CitusMotion.reduced(context)
        ? const Duration(seconds: 1)
        : const Duration(milliseconds: 50);
    _timer = Timer.periodic(step, (timer) {
      setState(() => _elapsed += step);
      if (_elapsed >= widget.duration) timer.cancel();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color =
        theme.snackBarTheme.actionTextColor ?? theme.colorScheme.inversePrimary;
    final total = widget.duration.inMilliseconds;
    final left = total <= 0
        ? 0.0
        : (1 - _elapsed.inMilliseconds / total).clamp(0.0, 1.0);
    return ExcludeSemantics(
      child: SizedBox.square(
        key: const ValueKey('undo-ring'),
        dimension: widget.size,
        child: CustomPaint(
          painter: _RingPainter(left: left, color: color),
        ),
      ),
    );
  }
}

final class _RingPainter extends CustomPainter {
  const _RingPainter({required this.left, required this.color});

  /// What is left, from 1 (full) to 0.
  final double left;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 2.0;
    final rect = (Offset.zero & size).deflate(stroke / 2);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawOval(rect, paint..color = color.withValues(alpha: 0.25));
    if (left > 0) {
      canvas.drawArc(
        rect,
        -math.pi / 2,
        2 * math.pi * left,
        false,
        paint..color = color,
      );
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.left != left || old.color != color;
}
