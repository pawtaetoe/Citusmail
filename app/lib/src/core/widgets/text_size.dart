// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:math' show max;

import 'package:flutter/material.dart';

/// The room [text] takes in [style], wrapping at [maxWidth].
Size textSizeOf(
  BuildContext context,
  String text,
  TextStyle? style, {
  double maxWidth = double.infinity,
}) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
  )..layout(maxWidth: maxWidth);
  final size = painter.size;
  painter.dispose();
  return size;
}

/// The least width [text] needs in [style] without breaking a word.
double longestWordOf(BuildContext context, String text, TextStyle? style) =>
    [for (final word in text.split(' ')) textSizeOf(context, word, style).width]
        .reduce(max);
