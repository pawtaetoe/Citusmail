// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:citusmail/src/features/accounts/state/account_names.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/second_account.dart';
import 'support/test_app.dart';

void main() {
  late TestApp app;
  setUp(() async => app = await TestApp.create()); // alice@citusmail.test
  tearDown(() => app.dispose());

  List<String> names(List<String> others) {
    for (final email in others) {
      addSecondAccount(app.store, email: email, subjects: []);
    }
    return AccountNames.short(app.store.accounts.all()).values.toList();
  }

  test('one account needs no name', () => expect(names([]), isEmpty));

  test('the part before the @ when no other has it', () {
    expect(names(['work@example.com']), ['alice', 'work']);
  });

  test('else the domain, whatever the case', () {
    expect(names(['Alice@example.com']), ['citusmail.test', 'example.com']);
  });

  test('else the whole address', () {
    expect(names(['alice@example.com', 'work@example.com']), [
      'citusmail.test',
      'alice@example.com',
      'work',
    ]);
  });
}
