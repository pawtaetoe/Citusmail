// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:mail_sort/mail_sort.dart';
import 'package:test/test.dart';

/// [start], then filler so that an emoji's first half is the last of
/// [limit] code units.
String _emojiAcross(int limit, String start, [String filler = ' ']) =>
    '${start.padRight(limit - 1, filler)}🎟 and more';

void main() {
  group('a cut never leaves half an emoji', () {
    test('in a long subject', () {
      final subject = _emojiAcross(500, 'Your tickets for Harbour Walk ');
      expect(EventText.titleIn(subject, ''), 'Harbour Walk');
    });

    test('in a long body', () {
      const line = '\nVenue: Harbour Hall ';
      final text = _emojiAcross(20000, '${'x' * 1000}$line');
      expect(EventText.venueIn(text), 'Harbour Hall');
    });

    test('in a quoted return policy', () {
      const start = 'Returns are accepted until 30 November 2026 ';
      final quote = ReturnWindows.policyIn(
        _emojiAcross(197, start, 'a'),
        sent: DateTime.utc(2026, 11),
      )?.quote;
      expect(quote, '${start.padRight(196, 'a')}…');
    });

    test('in the reason an AI gives', () {
      final reason = _emojiAcross(AiSortAnswer.maxReason - 1, '', 'a');
      expect(
        AiSortAnswer.cleanReason(reason),
        '${'a' * (AiSortAnswer.maxReason - 2)}…',
      );
    });
  });

  group('cutText', () {
    for (final (what, text, length, cut) in [
      ('a short text', 'ab', 3, 'ab'),
      ('a text of the length', 'abc', 3, 'abc'),
      ('a longer text', 'abcd', 3, 'abc'),
      ('a cut before an emoji', 'ab🎟', 2, 'ab'),
      ('a cut inside an emoji', 'ab🎟', 3, 'ab'),
      ('a cut after an emoji', 'ab🎟c', 4, 'ab🎟'),
      ('a length of nothing', '🎟', 0, ''),
    ]) {
      test('of $what', () => expect(cutText(text, length), cut));
    }
  });
}
