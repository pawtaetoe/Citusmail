// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'src/app/app.dart';
import 'src/background/background_mail.dart';
import 'src/background/background_offline.dart';
import 'src/background/background_vectors.dart';
import 'src/features/accounts/state/oauth_browser.dart';
import 'src/services/embedding_model.dart';

export 'src/app/app.dart' show CitusmailApp, appName;

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // The embedding model is only ever read in background isolates.
  EmbeddingModel.markUiIsolate();
  if (Platform.isAndroid) {
    OAuthBrowser.listenForAndroidAnswers();
    // Edge to edge on every Android version, as Android 15 and later
    // require: the app draws under the system bars, and every screen
    // keeps its content clear of them by the room they take on this
    // phone (SafeArea, the sheets' insets), not by a fixed size.
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
  }
  LicenseRegistry.addLicense(_fontLicense);
  LicenseRegistry.addLicense(_embeddingLicense);
  runApp(const CitusmailApp());
}

/// The bundled fonts' licences, shown on the licences page.
Stream<LicenseEntry> _fontLicense() async* {
  yield LicenseEntryWithLineBreaks(const [
    'IBM Plex Sans',
    'IBM Plex Sans Condensed',
  ], await rootBundle.loadString('assets/fonts/IBMPlexSans/OFL.txt'));
  yield LicenseEntryWithLineBreaks(const [
    'Phosphor Icons',
  ], await rootBundle.loadString('assets/fonts/Phosphor/LICENSE.txt'));
}

/// The bundled text embedding's licence (read only when the licences
/// page is opened; the model itself is never read here).
Stream<LicenseEntry> _embeddingLicense() async* {
  yield LicenseEntryWithLineBreaks(const [
    'potion-multilingual-128M (on-device text embedding)',
  ], await rootBundle.loadString('assets/models/LICENSE.txt'));
}

/// Android: the periodic background check (started by BackgroundSyncWorker).
@pragma('vm:entry-point')
Future<void> backgroundSyncMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  await BackgroundMail.runOnce();
}

/// Android: the vectors of older mail, while charging and idle (started
/// by VectorBackfillWorker).
@pragma('vm:entry-point')
Future<void> vectorBackfillMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  await BackgroundVectors.runOnce();
}

/// Android: the text of recent mail for "Available offline", on Wi-Fi
/// while charging (started by OfflineMailWorker).
@pragma('vm:entry-point')
Future<void> offlineMailMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  await BackgroundOffline.runOnce();
}

/// Android: "Instant mail" (started by InstantMailService).
@pragma('vm:entry-point')
Future<void> instantMailMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  await BackgroundMail.runInstant();
}
