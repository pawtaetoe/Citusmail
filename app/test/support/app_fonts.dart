// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:io';

import 'package:flutter/services.dart';

/// The app's own font, so text is as wide as in the app: the test font
/// draws every letter as a square.
Future<void> loadAppFonts() async {
  final loader = FontLoader('IBMPlexSans');
  for (final file in Directory('assets/fonts/IBMPlexSans').listSync()) {
    if (file is File && file.path.endsWith('.ttf')) {
      loader.addFont(
        Future.value(ByteData.view(file.readAsBytesSync().buffer)),
      );
    }
  }
  await loader.load();
}
