// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/widgets.dart';

/// The app's colours, in one place: "paper and lagoon". Warm, paper-like
/// neutrals for everything you read, a deep spruce sidebar as the one cool
/// dark element, lagoon green strictly for what you can act on (buttons,
/// links, the open row) and one citrus accent strictly for what is
/// time-sensitive (new mail counts, "today", "in 2 days", the "New
/// message" button).
///
/// Text colours meet WCAG AA (4.5:1) on the backgrounds they are used on.
abstract final class CitusPalette {
  static const spruce = Color(0xFF15332E);
  static const spruceDark = Color(0xFF111917);
  static const citrus = Color(0xFFF4B740);
  static const onCitrus = Color(0xFF2B1D00);
  static const lagoon = Color(0xFF0F7A69);
  static const lagoonLight = Color(0xFF5DCAB4);

  /// The message list's background: a warm off-white.
  static const paper = Color(0xFFF4F2EC);

  /// Text on paper: a warm near-black.
  static const ink = Color(0xFF1B1A17);

  /// Charts of how one total splits (the year's subscriptions): one
  /// lagoon ramp, the biggest part darkest on light and brightest on
  /// dark, so the parts read as one family and stay apart from senders'
  /// avatar colours. Neighbouring steps can be told apart, the parts are
  /// split by gaps and named in a legend, so colour is never the only
  /// clue. Citrus marks a part that is time-sensitive (it renews this
  /// week), as everywhere else.
  static const chartLight = [
    Color(0xFF0B5E51),
    Color(0xFF0F7A69),
    Color(0xFF3FA08C),
    Color(0xFF7BC4B3),
    Color(0xFFB5E0D5),
  ];
  static const chartDark = [
    Color(0xFF8FE0CE),
    Color(0xFF5DCAB4),
    Color(0xFF2FA58F),
    Color(0xFF1C7E6D),
    Color(0xFF16594E),
  ];

  /// [chartLight] or [chartDark].
  static List<Color> chart(Brightness brightness) =>
      brightness == Brightness.dark ? chartDark : chartLight;
}
