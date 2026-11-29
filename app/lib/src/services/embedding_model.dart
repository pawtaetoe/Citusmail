// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:mail_embed/mail_embed.dart';

/// The bundled text embedding (app/assets/models/, MIT): what tells the
/// background work what an email is about, in any language. 15 MB, read
/// only in background isolates (the sync worker, the store reader, the
/// Android backfill), when there is mail to embed, and dropped when idle
/// ([LazyEmbedder]); never at start-up, never on the UI isolate.
abstract final class EmbeddingModel {
  /// The asset's key.
  static const asset = 'assets/models/mail-embed-54k-256d.bin';

  static const _channel = MethodChannel('citusmail/model');

  /// Marks this isolate as the UI's (main() does): the model is never
  /// read here; [bytes] refuses.
  static void markUiIsolate() => _onUiIsolate = true;
  static bool _onUiIsolate = false;

  /// Whether this isolate was marked as the UI's.
  static bool get onUiIsolate => _onUiIsolate;

  /// How the model's bytes are read in a background isolate: from the
  /// app's bundle on a desktop, from the APK at the asset's offset on
  /// Android (located through the platform, with this root isolate's
  /// token). Made here, on the UI isolate, without reading anything; the
  /// closure is sent to the isolate that embeds.
  static EmbeddingBytes loader() {
    final token = Platform.isAndroid ? RootIsolateToken.instance : null;
    return () => bytes(token: token);
  }

  /// The model's bytes, read in this isolate. Throws on the UI isolate
  /// ([markUiIsolate]), and when the model can't be found.
  @visibleForTesting
  static Future<Uint8List> bytes({
    RootIsolateToken? token,
    String? file,
  }) async {
    if (_onUiIsolate) {
      throw StateError('the embedding model is never read on the UI isolate');
    }
    if (file != null) return File(file).readAsBytes();
    if (Platform.isAndroid) return _fromApk(token);
    return File(bundledFile()).readAsBytes();
  }

  /// On a desktop: the asset in the app's bundle, next to the executable
  /// (`data/flutter_assets/` on Linux and Windows).
  static String bundledFile() {
    final dir = File(Platform.resolvedExecutable).parent.path;
    return '$dir${Platform.pathSeparator}data${Platform.pathSeparator}'
        'flutter_assets${Platform.pathSeparator}'
        '${asset.replaceAll('/', Platform.pathSeparator)}';
  }

  /// Android: the asset is stored uncompressed in the APK; the platform
  /// says where (file, offset, length) and it is read from there. Nothing
  /// is copied to disk, and the bytes never pass through the UI isolate.
  static Future<Uint8List> _fromApk(RootIsolateToken? token) async {
    if (token != null) {
      BackgroundIsolateBinaryMessenger.ensureInitialized(token);
    }
    final where = await _channel.invokeMapMethod<String, Object?>(
      'locate',
      asset,
    );
    final path = where?['path'] as String?;
    final offset = (where?['offset'] as num?)?.toInt() ?? 0;
    final length = (where?['length'] as num?)?.toInt();
    if (path == null || length == null) {
      throw const FileSystemException('the embedding model is not bundled');
    }
    final file = await File(path).open();
    try {
      await file.setPosition(offset);
      final bytes = await file.read(length);
      if (bytes.length != length) {
        throw const FileSystemException('the embedding model is cut short');
      }
      return bytes;
    } finally {
      await file.close();
    }
  }
}

/// What the device says of its power (and its network), for the work
/// done only while it can spare them: the vector backfill and "Available
/// offline".
final class PowerState {
  const PowerState({
    required this.charging,
    this.powerSave = false,
    this.batteryLow = false,
    this.unmetered,
  });

  /// On mains power or charging; null when it can't be told.
  final bool? charging;

  /// Battery saving is on.
  final bool powerSave;

  /// The battery is low.
  final bool batteryLow;

  /// On a network that isn't metered (Wi-Fi, not mobile data), as Android
  /// says; null when it can't be told (a desktop).
  final bool? unmetered;

  static const unknown = PowerState(charging: null);

  @override
  String toString() =>
      'PowerState(charging: $charging, powerSave: $powerSave, '
      'batteryLow: $batteryLow, unmetered: $unmetered)';
}

/// How fast the desktop backfill goes for [power]: briskly on mains
/// power, slowly (small steps with long pauses) when it can't be told,
/// not at all on battery or in battery saving.
Duration? desktopBackfillPace(PowerState power) {
  if (power.powerSave || power.batteryLow) return null;
  return switch (power.charging) {
    true => const Duration(milliseconds: 10),
    null => const Duration(milliseconds: 250),
    false => null,
  };
}

/// [desktopBackfillPace] of this computer now. A top-level function, so
/// it is sent to the sync worker and asked there before each page.
Future<Duration?> desktopBackfillPolicy() async =>
    desktopBackfillPace(await DesktopPower.read());

/// The Android app's catch-up of recent mail (the backfill itself runs
/// in WorkManager while charging): a gentle pace, only asked for when
/// battery saving is off.
Duration? catchUpPolicy() => const Duration(milliseconds: 20);

/// Reads a desktop's power: Linux from /sys/class/power_supply (no
/// D-Bus, no permission), Windows from GetSystemPowerStatus. Unknown
/// elsewhere, or when it can't be read.
abstract final class DesktopPower {
  static Future<PowerState> read({
    String sysfs = '/sys/class/power_supply',
  }) async {
    try {
      if (Platform.isLinux) return linux(sysfs);
      if (Platform.isWindows) return _windows();
    } on Object {
      // Unknown.
    }
    return PowerState.unknown;
  }

  /// From the kernel's power supplies: on mains when an adapter is
  /// online, on battery when none is and a battery discharges, on mains
  /// too with no battery at all (a desktop); unknown without either.
  /// A few tiny files of /sys, read synchronously (in the worker).
  @visibleForTesting
  static PowerState linux(String sysfs) {
    final dir = Directory(sysfs);
    if (!dir.existsSync()) return PowerState.unknown;
    var mainsOnline = false;
    var sawMains = false;
    var discharging = false;
    var sawBattery = false;
    var low = false;
    for (final entry in dir.listSync(followLinks: false)) {
      String? read(String name) {
        final f = File('${entry.path}/$name');
        return f.existsSync() ? f.readAsStringSync().trim() : null;
      }

      final type = read('type');
      if (type == 'Mains' || type == 'USB') {
        sawMains = true;
        if (read('online') == '1') mainsOnline = true;
      } else if (type == 'Battery') {
        // Devices' batteries (a mouse) say so.
        if (read('scope') == 'Device') continue;
        sawBattery = true;
        final status = read('status');
        if (status == 'Discharging') discharging = true;
        final capacity = int.tryParse(read('capacity') ?? '');
        if (capacity != null && capacity <= 15) low = true;
      }
    }
    if (mainsOnline) return const PowerState(charging: true);
    if (sawBattery) {
      return PowerState(charging: !discharging, batteryLow: discharging && low);
    }
    if (sawMains) return const PowerState(charging: false);
    return PowerState.unknown;
  }

  /// GetSystemPowerStatus (kernel32): AC line status, battery flags and
  /// the battery saver flag.
  static PowerState _windows() {
    final kernel = DynamicLibrary.open('kernel32.dll');
    final getStatus = kernel
        .lookupFunction<
          Int32 Function(Pointer<Uint8>),
          int Function(Pointer<Uint8>)
        >('GetSystemPowerStatus');
    final alloc = kernel
        .lookupFunction<
          Pointer<Uint8> Function(Uint32, IntPtr),
          Pointer<Uint8> Function(int, int)
        >('LocalAlloc');
    final free = kernel
        .lookupFunction<
          Pointer<Void> Function(Pointer<Uint8>),
          Pointer<Void> Function(Pointer<Uint8>)
        >('LocalFree');
    // SYSTEM_POWER_STATUS: 4 bytes of flags, 2 DWORDs. LPTR: zeroed.
    final status = alloc(0x40, 12);
    if (status == nullptr) return PowerState.unknown;
    try {
      if (getStatus(status) == 0) return PowerState.unknown;
      final ac = status[0]; // 0 offline, 1 online, 255 unknown
      final battery = status[1]; // 2 low, 4 critical, 128 none, 255 unknown
      final saver = status[3] == 1;
      return PowerState(
        charging: ac == 1 ? true : (ac == 0 ? false : null),
        powerSave: saver,
        batteryLow: ac != 1 && battery != 255 && battery & 0x06 != 0,
      );
    } finally {
      free(status);
    }
  }
}
