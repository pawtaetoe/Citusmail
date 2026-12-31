// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:io';

import 'package:citusmail/src/core/theme/citusmail_theme.dart';
import 'package:flutter/services.dart';

/// The app's own fonts, so text is as wide as in the app: the test font
/// draws every letter as a square.
Future<void> loadAppFonts() async {
  for (final family in [
    CitusmailTheme.fontFamily,
    CitusmailTheme.condensedFamily,
  ]) {
    final loader = FontLoader(family);
    for (final file in Directory('assets/fonts/$family').listSync()) {
      if (file is File && file.path.endsWith('.ttf')) {
        loader.addFont(
          Future.value(ByteData.view(file.readAsBytesSync().buffer)),
        );
      }
    }
    await loader.load();
  }
}
