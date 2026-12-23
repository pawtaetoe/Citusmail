// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:citusmail/src/features/compose/state/sign_off_book.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_store/mail_store.dart';

import 'support/test_app.dart';

void main() {
  late TestApp app;
  late SignOffBook book;

  setUp(() async {
    app = await TestApp.create();
    book = SignOffBook(app.services);
  });

  tearDown(() => app.dispose());

  test('a sign-off is added, set as an account default and removed', () {
    final added = book.add(name: 'Work', text: 'Regards', separator: false);
    final account = book.accounts.first;

    expect(book.all().single.name, 'Work');

    book.setDefaults(
      account,
      SignOffDefaults(newMail: added.id, changedAt: DateTime.now().toUtc()),
    );

    expect(book.defaultsFor(account).newMail, added.id);

    book.remove(added);

    expect(book.all(), isEmpty);
  });

  test('the example starts with the greeting', () {
    expect(book.example, startsWith('Best regards,\n'));
  });
}
