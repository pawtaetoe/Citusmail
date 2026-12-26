// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:mail_protocol/mail_protocol.dart';
import 'package:test/test.dart';

void main() {
  test('UTF-8 escapes are decoded', () {
    expect(tryDecodeComponent('caf%C3%A9%40x+y'), 'café@x+y');
  });

  test('a broken escape is null', () {
    expect(tryDecodeComponent('50%off'), isNull);
  });

  test('bytes that are not UTF-8 are null', () {
    expect(tryDecodeComponent('caf%E9'), isNull);
  });
}
