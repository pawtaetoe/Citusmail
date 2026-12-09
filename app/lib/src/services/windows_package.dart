// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:ffi';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// Whether this copy of the app runs from an MSIX package (the Microsoft
/// Store build, packaging/windows/build-msix.ps1), and what changes then.
///
/// A packaged app's new files under AppData are written to a private
/// folder of the package and merged back only for the app itself: the
/// app finds its database where it always does, but another program
/// given such a path finds nothing there. Files handed to other apps (an
/// event for the calendar) therefore go to the package's own data folder,
/// whose real path every program of the user can open.
abstract final class WindowsPackage {
  static bool _asked = false;
  static String? _familyName;

  /// The package family name (`Publisher.Citusmail_1a2b3c4d5e6f7`) when
  /// the app runs packaged, null otherwise (the installer build, Linux,
  /// Android) or when it can't be told.
  static String? get familyName {
    if (!_asked) {
      _asked = true;
      _familyName = _readFamilyName();
    }
    return _familyName;
  }

  /// Whether the app runs from an MSIX package.
  static bool get isPackaged => familyName != null;

  /// Where files for other apps go: the package's own data folder
  /// (`%LOCALAPPDATA%\Packages\<family>\LocalState`, what Windows calls
  /// ApplicationData.LocalFolder), never redirected. Null when the app
  /// isn't packaged; files then go where they always did.
  static Directory? folderForOtherApps() {
    final family = familyName;
    if (family == null) return null;
    final path = localStatePath(Platform.environment['LOCALAPPDATA'], family);
    return path == null ? null : Directory(path);
  }

  /// `<localAppData>\Packages\<family>\LocalState`, or null without a
  /// local AppData folder.
  @visibleForTesting
  static String? localStatePath(String? localAppData, String family) {
    if (localAppData == null || localAppData.isEmpty) return null;
    final base = localAppData.endsWith(r'\')
        ? localAppData.substring(0, localAppData.length - 1)
        : localAppData;
    return '$base\\Packages\\$family\\LocalState';
  }

  /// GetCurrentPackageFamilyName (kernel32, Windows 8 and later): 0 and
  /// the name when packaged, APPMODEL_ERROR_NO_PACKAGE (15700) when not.
  static String? _readFamilyName() {
    if (!Platform.isWindows) return null;
    try {
      final kernel = DynamicLibrary.open('kernel32.dll');
      final getName = kernel
          .lookupFunction<
            Int32 Function(Pointer<Uint32>, Pointer<Uint16>),
            int Function(Pointer<Uint32>, Pointer<Uint16>)
          >('GetCurrentPackageFamilyName');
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
      // A length (UINT32), then room for the name in UTF-16 (at most 64
      // characters and the terminating zero). LPTR: zeroed.
      const chars = 128;
      final block = alloc(0x40, 8 + chars * 2);
      if (block == nullptr) return null;
      try {
        final length = Pointer<Uint32>.fromAddress(block.address);
        final name = Pointer<Uint16>.fromAddress(block.address + 8);
        length.value = chars;
        if (getName(length, name) != 0) return null;
        final n = length.value; // includes the terminating zero
        if (n <= 1 || n > chars) return null;
        return String.fromCharCodes(name.asTypedList(n - 1));
      } finally {
        free(block);
      }
    } on Object {
      return null;
    }
  }
}
