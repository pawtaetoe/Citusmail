// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';

import 'ui_tokens.dart';

/// A bar at the left of the row being shown, so tint isn't the only sign.
/// Goes in the row's [Stack].
final class CitusCurrentBar extends StatelessWidget {
  const CitusCurrentBar(this.color, {super.key});

  final Color color;

  @override
  Widget build(BuildContext context) => Positioned(
    left: 0,
    top: 9,
    bottom: 9,
    child: Container(
      width: 3,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(CitusTokens.radiusMark),
      ),
    ),
  );
}
