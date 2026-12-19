// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// The app's own sync engine (inbox checks, full syncs, IDLE) while the
/// app is hidden. On phones it pauses after [pauseAfter] away, leaving the
/// mail to Android's background check and Instant mail; it starts again,
/// syncing every account, on return. On desktop it keeps running, so a
/// minimized window still gets mail.
///
/// Changes are applied one at a time: a start always waits for the stop
/// before it. Once disposed, a start not yet begun is dropped and one
/// still running is followed by a stop, so nothing keeps syncing.
final class ForegroundSync {
  ForegroundSync({
    required this.start,
    required this.stop,
    bool? pauseWhenHidden,
    this.pauseAfter = defaultPauseAfter,
  }) : pauseWhenHidden =
           pauseWhenHidden ?? (Platform.isAndroid || Platform.isIOS);

  /// Starts the engine (and tells the background path the app syncs).
  final Future<void> Function() start;

  /// Stops the engine (and hands the mail to the background path).
  final Future<void> Function() stop;

  /// Whether hiding the app pauses the engine (phones: battery).
  final bool pauseWhenHidden;

  /// A short switch to another app (a sign-in code) keeps the connections.
  final Duration pauseAfter;

  static const defaultPauseAfter = Duration(minutes: 1);

  Timer? _pending;
  bool _paused = false;
  bool _disposed = false;
  Future<void> _changes = Future.value();

  /// Whether the engine is paused (or pausing).
  bool get paused => _paused;

  /// The first start, when the mail screen opens.
  Future<void> begin() => _change(_start);

  /// The app went to the background: a pause once it stays away.
  void hidden() {
    if (_disposed || !pauseWhenHidden || _paused || _pending != null) return;
    _pending = Timer(pauseAfter, () {
      _pending = null;
      _paused = true;
      unawaited(_change(stop));
    });
  }

  /// The app is back. True when the engine was paused and now starts
  /// afresh (it syncs every account), so no other look is needed.
  bool shown() {
    _pending?.cancel();
    _pending = null;
    if (_disposed || !_paused) return false;
    _paused = false;
    unawaited(_change(_start));
    return true;
  }

  /// The mail screen closed: no pause after it, and no start still on
  /// its way (see [_start]).
  void dispose() {
    _disposed = true;
    _pending?.cancel();
    _pending = null;
  }

  /// A start that sees [dispose] before it begins is dropped; one that
  /// sees it while starting stops again, in the same change.
  Future<void> _start() async {
    if (_disposed) return;
    try {
      await start();
    } finally {
      if (_disposed) await stop();
    }
  }

  Future<void> _change(Future<void> Function() change) =>
      _changes = _changes.then((_) async {
        try {
          await change();
        } on Object catch (e) {
          // Not fatal: the next change (or a resume) tries again.
          debugPrint('foreground sync: ${e.runtimeType}');
        }
      });
}
