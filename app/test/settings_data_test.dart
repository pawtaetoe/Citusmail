// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:citusmail/src/features/settings/state/settings_data.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_sync/mail_sync.dart';

import 'support/test_app.dart';

void main() {
  late TestApp app;
  late SettingsData data;

  setUp(() async {
    app = await TestApp.create();
    data = SettingsData(app.store);
  });

  tearDown(() => app.dispose());

  test('keep mail is read and written through the store', () {
    data.keepMail = KeepMail.year;

    expect(data.keepMail, KeepMail.year);
    expect(KeepMail.read(app.store), KeepMail.year);
  });

  test('tips are on until turned off', () {
    expect(data.tipsOn, isTrue);

    data.tipsOn = false;

    expect(data.tipsOn, isFalse);
    expect(SyncedPreferences.tipsOff.read(app.store.settings), isTrue);
  });

  test('nothing is learned or checked yet in a fresh store', () {
    expect(data.learnedAnything, isFalse);
    expect(data.lastBackgroundCheck, isNull);
    expect(data.accounts.all(), isNotEmpty);
    expect(data.serverRulesStatus(data.accounts.all().first.id), isNull);
  });
}
