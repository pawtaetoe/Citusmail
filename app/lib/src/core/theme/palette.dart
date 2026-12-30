// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart' show ColorScheme, Colors;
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

  /// Status colours, solid with a readable on-colour (4.5:1), except
  /// the warning pair, which is a tinted background with its text.
  static const successLight = Color(0xFF1F7A44);
  static const onSuccessLight = Colors.white;
  static const successDark = Color(0xFF4CC27F);
  static const onSuccessDark = Color(0xFF002112);
  static const warningLight = Color(0xFFFFF1CC);
  static const onWarningLight = Color(0xFF5C3B00);
  static const warningDark = Color(0xFF3D2E0A);
  static const onWarningDark = Color(0xFFFFDFA0);
  static const dangerLight = Color(0xFFC03535);
  static const onDangerLight = Colors.white;
  static const dangerDark = Color(0xFFE5645F);
  static const onDangerDark = Color(0xFF2B0000);

  /// "Synced" dot on the always-dark sidebar.
  static const syncedOnSpruce = Color(0xFF6FD6A8);

  /// Problem marker on the always-dark sidebar.
  static const problemOnSpruce = Color(0xFFFFB4A8);

  /// Text and marks on the spruce hero and sidebar.
  static const onSpruce = Colors.white;

  /// Secondary text on a phone header's chrome, by brightness.
  static const chromeMutedLight = Color(0xFFB7C6C1);
  static const chromeMutedDark = Color(0xFFB3C9C3);

  /// Lagoon's on-colour and containers, by brightness.
  static const onLagoonDark = Color(0xFF00201A);
  static const lagoonContainerLight = Color(0xFFD6EFE7);
  static const lagoonContainerDark = Color(0xFF1C3E37);
  static const onLagoonContainerLight = Color(0xFF06322B);
  static const onLagoonContainerDark = Color(0xFFC6EDE4);
  static const lagoonSoftLight = Color(0xFFDDEAE6);
  static const lagoonSoftDark = Color(0xFF243532);

  /// Initials and frame on a sender's stamp.
  static const onStamp = Color(0xFFFFFFFF);

  /// Sender avatars: muted, distinct hues; white initials stay above 4.5:1.
  static const avatars = [
    Color(0xFF2F6F8F),
    Color(0xFF3D7A4A),
    Color(0xFF9A5B13),
    Color(0xFFB03A48),
    Color(0xFF3E5C9A),
    Color(0xFF0F7A69),
    Color(0xFFA23E7C),
    Color(0xFF55636E),
  ];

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

/// The scheme's colours by what they are in a message (docs/design.md).
extension PostColors on ColorScheme {
  /// Behind a message's header.
  Color get envelope => surfaceContainerHigh;

  /// Behind the message itself.
  Color get letter => surfaceContainerLowest;

  /// The line along the envelope's flap.
  Color get flapLine => outline;
}
