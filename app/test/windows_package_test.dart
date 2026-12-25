// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:io';

import 'package:citusmail/src/services/windows_package.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the package data folder is under LOCALAPPDATA\\Packages', () {
    expect(
      WindowsPackage.localStatePath(
        r'C:\Users\ana\AppData\Local',
        'Fluminaris.Citusmail_1a2b3c4d5e6f7',
      ),
      r'C:\Users\ana\AppData\Local\Packages'
      r'\Fluminaris.Citusmail_1a2b3c4d5e6f7\LocalState',
    );
    expect(
      WindowsPackage.localStatePath(r'C:\Local\', 'P_x'),
      r'C:\Local\Packages\P_x\LocalState',
    );
  });

  test('no folder without a local AppData folder', () {
    expect(WindowsPackage.localStatePath(null, 'P_x'), isNull);
    expect(WindowsPackage.localStatePath('', 'P_x'), isNull);
  });

  test('only a Windows app can be packaged', () {
    if (Platform.isWindows) return;
    expect(WindowsPackage.isPackaged, isFalse);
    expect(WindowsPackage.familyName, isNull);
    expect(WindowsPackage.folderForOtherApps(), isNull);
  });
}
