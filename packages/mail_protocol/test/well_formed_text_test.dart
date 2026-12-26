// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:mail_protocol/mail_protocol.dart';
import 'package:test/test.dart';

void main() {
  final high = String.fromCharCode(0xD83D), low = String.fromCharCode(0xDE00);
  group('wellFormedText', () {
    for (final (what, text, out) in [
      ('nothing', '', ''),
      ('a whole pair', 'a😀b', 'a😀b'),
      ('a lone high half', 'a${high}b', 'a�b'),
      ('a lone low half', 'a${low}b', 'a�b'),
      ('halves the wrong way round', '$low$high', '��'),
    ]) {
      test('of $what', () => expect(wellFormedText(text), out));
    }
  });
}
