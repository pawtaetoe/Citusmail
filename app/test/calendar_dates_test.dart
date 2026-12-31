// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:citusmail/src/features/calendar/state/calendar_dates.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('mondayOf', () {
    test('a Monday is its own week start', () {
      expect(mondayOf(DateTime(2025, 3, 10)), DateTime(2025, 3, 10));
    });

    test('a Sunday belongs to the week before', () {
      expect(mondayOf(DateTime(2025, 3, 16)), DateTime(2025, 3, 10));
    });

    test('crosses a month boundary', () {
      expect(mondayOf(DateTime(2025, 4, 2)), DateTime(2025, 3, 31));
    });

    test('crosses a year boundary', () {
      expect(mondayOf(DateTime(2026, 1, 1)), DateTime(2025, 12, 29));
    });

    test('drops the time of day', () {
      expect(mondayOf(DateTime(2025, 3, 13, 23, 59)), DateTime(2025, 3, 10));
    });

    test('stays at midnight across a DST change', () {
      // Spans the US spring-forward on 2025-03-09.
      final monday = mondayOf(DateTime(2025, 3, 12, 12));
      expect(monday, DateTime(2025, 3, 10));
      expect(monday.hour, 0);
    });
  });

  group('monthOfWeek', () {
    final monday = DateTime(2026, 12, 28);

    test('the week with today in it goes under today\'s month', () {
      expect(
        monthOfWeek(monday, today: DateTime(2027, 1, 1)),
        DateTime(2027, 1),
      );
    });

    test('any other week goes under its Monday\'s month', () {
      expect(
        monthOfWeek(monday, today: DateTime(2027, 1, 4)),
        DateTime(2026, 12),
      );
    });
  });
}
