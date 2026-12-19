// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/services.dart';

/// Android's changes of power and network while the app runs: plugged
/// in or out, battery low or okay, battery saving, and the network
/// becoming metered or not (PowerChanges.kt). Android tells the app;
/// nothing is polled, and nothing is registered while no one listens.
abstract final class PowerChanges {
  static const _channel = EventChannel('citusmail/power-changes');

  /// One event per change; read the power itself after it.
  static Stream<void> android() => _channel.receiveBroadcastStream();
}
