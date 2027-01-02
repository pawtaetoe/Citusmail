// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';

import 'text_size.dart';

/// Wrapping text, smaller only where its longest word would break.
final class WordFitText extends StatelessWidget {
  const WordFitText(
    this.text, {
    super.key,
    required this.style,
    this.textKey,
    this.textAlign,
  });

  final String text;
  final TextStyle style;
  final Key? textKey;
  final TextAlign? textAlign;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final scaler = MediaQuery.textScalerOf(context);
        final size = style.fontSize!;
        // A pixel spare for rounding.
        final fit =
            (constraints.maxWidth - 1) / longestWordOf(context, text, style);
        return Text(
          text,
          key: textKey,
          style: style,
          textAlign: textAlign,
          textScaler: fit < 1
              ? TextScaler.linear(scaler.scale(size) / size * fit)
              : scaler,
        );
      },
    );
  }
}
