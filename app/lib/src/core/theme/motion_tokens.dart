// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';

/// How things move, in one place: every duration and curve in the app is
/// one of these. Short, so nothing waits on an animation; none at all
/// when the system asks for less motion (see [of]).
abstract final class CitusMotion {
  /// A button giving under the finger.
  static const press = Duration(milliseconds: 100);

  /// Small changes: the reader's content, a count, the unread dot.
  static const short = Duration(milliseconds: 150);

  /// A section folding, its chevron turning.
  static const fold = Duration(milliseconds: 200);

  /// A row growing into the open message (phones), and back; one tab
  /// fading through to another.
  static const medium = Duration(milliseconds: 300);

  /// One sweep of the light across rows still loading (it repeats while
  /// they load).
  static const shimmer = Duration(milliseconds: 1400);

  /// Material's standard easing, for things that move on screen.
  static const standard = Easing.standard;

  /// A popover springing open from its trigger; it closes in [press].
  static const popoverSpring = SpringDescription(
    mass: 1,
    stiffness: 420,
    damping: 32,
  );

  /// The system asks for less motion (an accessibility setting).
  static bool reduced(BuildContext context) =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  /// [duration], or none when the system asks for less motion.
  static Duration of(BuildContext context, Duration duration) =>
      reduced(context) ? Duration.zero : duration;
}
