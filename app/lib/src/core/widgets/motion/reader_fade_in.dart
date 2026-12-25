// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';

import '../../theme/citusmail_theme.dart';

/// The reader's content easing in when another message opens: a short
/// fade and a small rise. Not on first showing (a phone's reader has just
/// grown into place).
final class ReaderFadeIn extends StatefulWidget {
  const ReaderFadeIn({super.key, required this.id, required this.child});

  /// What is shown; a new one fades in.
  final Object? id;
  final Widget child;

  @override
  State<ReaderFadeIn> createState() => _ReaderFadeInState();
}

final class _ReaderFadeInState extends State<ReaderFadeIn>
    with SingleTickerProviderStateMixin {
  late final _progress = AnimationController(
    vsync: this,
    duration: CitusMotion.short,
    value: 1,
  );
  late final _curve = CurvedAnimation(
    parent: _progress,
    curve: CitusMotion.standard,
  );

  @override
  void didUpdateWidget(ReaderFadeIn old) {
    super.didUpdateWidget(old);
    if (old.id != widget.id && !CitusMotion.reduced(context)) {
      _progress.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _curve.dispose();
    _progress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: _curve,
    child: AnimatedBuilder(
      animation: _curve,
      child: widget.child,
      builder: (context, child) => Transform.translate(
        offset: Offset(0, 8 * (1 - _curve.value)),
        child: child,
      ),
    ),
  );
}
