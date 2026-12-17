// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';

import '../../theme/citusmail_theme.dart';

/// Gives a little (to 98%) while pressed, like a real button.
final class PressScale extends StatefulWidget {
  const PressScale({super.key, required this.child});

  final Widget child;

  @override
  State<PressScale> createState() => _PressScaleState();
}

final class _PressScaleState extends State<PressScale> {
  bool _pressed = false;

  void _press(bool pressed) {
    if (pressed != _pressed) setState(() => _pressed = pressed);
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: (_) => _press(true),
    onPointerUp: (_) => _press(false),
    onPointerCancel: (_) => _press(false),
    child: AnimatedScale(
      scale: _pressed ? 0.98 : 1,
      duration: CitusMotion.of(context, CitusMotion.press),
      curve: CitusMotion.standard,
      child: widget.child,
    ),
  );
}

/// A number that rolls to its new value: up from below as it grows, down
/// from above as it shrinks.
final class CountSwitcher extends StatefulWidget {
  const CountSwitcher({super.key, required this.count, required this.builder});

  final int count;
  final Widget Function(BuildContext context, int count) builder;

  @override
  State<CountSwitcher> createState() => _CountSwitcherState();
}

final class _CountSwitcherState extends State<CountSwitcher> {
  bool _up = true;

  @override
  void didUpdateWidget(CountSwitcher old) {
    super.didUpdateWidget(old);
    if (old.count != widget.count) _up = widget.count > old.count;
  }

  @override
  Widget build(BuildContext context) {
    final current = ValueKey(widget.count);
    return AnimatedSwitcher(
      duration: CitusMotion.of(context, CitusMotion.short),
      switchInCurve: CitusMotion.standard,
      switchOutCurve: CitusMotion.standard,
      layoutBuilder: (shown, leaving) =>
          Stack(alignment: Alignment.center, children: [...leaving, ?shown]),
      transitionBuilder: (child, animation) {
        // The new number comes from where the count is heading; the old
        // one leaves the other way.
        final incoming = child.key == current;
        final from = (incoming == _up) ? 0.6 : -0.6;
        return FadeTransition(
          opacity: animation,
          child: SlideTransition(
            position: Tween(
              begin: Offset(0, from),
              end: Offset.zero,
            ).animate(animation),
            child: child,
          ),
        );
      },
      child: KeyedSubtree(
        key: current,
        child: widget.builder(context, widget.count),
      ),
    );
  }
}

/// Fades its child out once, as it appears (the unread dot of a message
/// just read). Then paints nothing.
final class FadeAway extends StatefulWidget {
  const FadeAway({super.key, required this.child});

  final Widget child;

  @override
  State<FadeAway> createState() => _FadeAwayState();
}

final class _FadeAwayState extends State<FadeAway>
    with SingleTickerProviderStateMixin {
  late final _progress = AnimationController(
    vsync: this,
    duration: CitusMotion.short,
    value: 1,
  )..reverse();

  @override
  void dispose() {
    _progress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      FadeTransition(opacity: _progress, child: widget.child);
}
