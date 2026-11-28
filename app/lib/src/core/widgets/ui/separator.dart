// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';

import '../../theme/citusmail_theme.dart';
import 'ui_tokens.dart';

/// A 1px hairline in the border colour, across ([Axis.horizontal]) or
/// down ([Axis.vertical]); with a [label] ("or"), the label sits in a
/// gap in the middle of the line.
final class CitusSeparator extends StatelessWidget {
  const CitusSeparator({
    super.key,
    this.axis = Axis.horizontal,
    this.label,
    this.indent = 0,
    this.spacing = 0,
  });

  final Axis axis;
  final String? label;

  /// Space before the line starts (a list's leading column).
  final double indent;

  /// Space on both sides of the line, along the other axis.
  final double spacing;

  @override
  Widget build(BuildContext context) {
    final tokens = CitusTokens.of(context);
    final line = axis == Axis.horizontal
        ? Container(height: 1, color: tokens.border)
        : Container(width: 1, color: tokens.border);
    final padding = axis == Axis.horizontal
        ? EdgeInsetsDirectional.only(
            start: indent,
            top: spacing,
            bottom: spacing,
          )
        : EdgeInsetsDirectional.only(top: indent, start: spacing, end: spacing);
    if (label == null || axis == Axis.vertical) {
      return Padding(padding: padding, child: line);
    }
    return Padding(
      padding: padding,
      child: Row(
        children: [
          Expanded(child: line),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: CitusSpace.m),
            child: Text(
              label!,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: tokens.mutedForeground),
            ),
          ),
          Expanded(child: line),
        ],
      ),
    );
  }
}
