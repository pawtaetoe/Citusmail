// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../theme/theme_extensions.dart';
import 'focus_ring.dart';

/// Status bar icons that read on a [background] of that brightness.
SystemUiOverlayStyle statusBarOn(Brightness background) => SystemUiOverlayStyle(
  statusBarColor: Colors.transparent,
  statusBarBrightness: background,
  statusBarIconBrightness: background == Brightness.dark
      ? Brightness.light
      : Brightness.dark,
);

/// The spruce chrome of a phone header, up behind the status bar. Controls
/// in it take its colours.
final class ChromeBand extends StatelessWidget {
  const ChromeBand({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = ChromeColors.of(context);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: statusBarOn(Brightness.dark),
      child: Material(
        color: colors.background,
        child: SafeArea(
          bottom: false,
          left: false,
          right: false,
          child: CitusChrome(
            colors: colors,
            child: CitusRingColor(color: colors.text, child: child),
          ),
        ),
      ),
    );
  }
}

/// Set under a [ChromeBand]. Not an inherited theme, so dialogs and sheets
/// opened from there keep the app's colours.
final class CitusChrome extends InheritedWidget {
  const CitusChrome({super.key, required this.colors, required super.child});

  final ChromeColors colors;

  static ChromeColors? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<CitusChrome>()?.colors;

  @override
  bool updateShouldNotify(CitusChrome old) => old.colors != colors;
}
