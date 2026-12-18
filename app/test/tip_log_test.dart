// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:citusmail/src/features/discover/state/tip_log.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/test_app.dart';

void main() {
  late TestApp app;
  setUp(() async => app = await TestApp.create());
  tearDown(() => app.dispose());

  test('couldTake asks without counting the tip as shown', () {
    final log = TipLog(app.store);
    expect(log.couldTake('screener', where: 1), isTrue);
    expect(log.seen, isEmpty);
    expect(log.take('trips', where: 2), isTrue);
    expect(log.couldTake('screener', where: 1), isFalse);
    expect(log.couldTake('trips', where: 2), isTrue);
  });

  test('each tip once, one per session, none when turned off', () {
    final log = TipLog(app.store);
    expect(log.take('trips', where: 1), isTrue);
    expect(log.take('trips', where: 1), isTrue);
    expect(log.take('trips', where: 2), isFalse);
    expect(log.take('snooze', where: 3), isFalse);
    expect(log.seen, {'trips'});

    log.enabled = false;
    expect(TipLog(app.store).take('trips', where: 1), isFalse);
  });

  test('dismissing is remembered by id', () {
    final log = TipLog(app.store);
    expect(log.dismissed('trips'), isFalse);
    log.dismiss('trips');
    expect(TipLog(app.store).dismissed('trips'), isTrue);
  });
}
