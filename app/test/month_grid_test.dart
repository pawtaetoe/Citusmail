// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:citusmail/src/core/theme/citusmail_theme.dart';
import 'package:citusmail/src/features/calendar/state/calendar_model.dart';
import 'package:citusmail/src/features/calendar/ui/month_grid.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_extract/mail_extract.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_sort/mail_sort.dart';

void main() {
  const left = LogicalKeyboardKey.arrowLeft;
  const right = LogicalKeyboardKey.arrowRight;
  const up = LogicalKeyboardKey.arrowUp;
  const down = LogicalKeyboardKey.arrowDown;

  CalendarItem bill(DateTime day) => CalendarItem(
    key: 'bill-${day.day}',
    source: CalendarSource.money,
    item: Reminder(
      kind: ReminderKind.billDue,
      company: 'telco.example',
      name: 'Telco',
      date: DateTime.utc(day.year, day.month, day.day),
      messageId: const MessageId(1),
    ),
    start: PlaceTime(day.year, day.month, day.day, hasTime: false),
    day: day,
    endsAt: DateTime(day.year, day.month, day.day + 1),
    messageId: const MessageId(1),
  );

  /// December 2026, from a Tuesday to a Thursday, a bill on every day.
  Future<void> open(
    WidgetTester tester, {
    TextDirection direction = TextDirection.ltr,
  }) async {
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: CitusmailTheme.light(),
        home: Directionality(
          textDirection: direction,
          child: Scaffold(
            body: MonthGrid(
              month: DateTime(2026, 12),
              week: null,
              today: DateTime(2026, 12, 25),
              busy: const {},
              picked: null,
              onMonth: (_) {},
              onWeek: (_) {},
              onFold: null,
              onPick: (_) {},
              now: DateTime(2026, 12, 25, 12),
              onOpen: (_) {},
              cellHeight: 100,
              itemsOn: (day) => [bill(day)],
            ),
          ),
        ),
      ),
    );
  }

  Finder cell(int day) => find.byKey(
    ValueKey('calendar-cell-${DateTime(2026, 12, day).toIso8601String()}'),
  );
  Finder chip(int day) => find.byKey(ValueKey('calendar-chip-bill-$day'));
  FocusNode focusOf(WidgetTester tester, Finder inkWell) => Focus.of(
    tester.element(
      find
          .descendant(of: inkWell, matching: find.byType(GestureDetector))
          .first,
    ),
  );

  Future<void> press(
    WidgetTester tester,
    Finder from,
    LogicalKeyboardKey key,
  ) async {
    focusOf(tester, from).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(key);
    await tester.pump();
  }

  for (final (name, from, key, to) in [
    ('right', 10, right, 11),
    ('left', 10, left, 9),
    ('down', 11, down, 18),
    ('up', 18, up, 11),
    ('down, no such weekday in the last row: the last day', 26, down, 31),
    ('up, no such weekday in the first row: the first day', 7, up, 1),
  ]) {
    testWidgets('arrow $name goes to the day, not to what is on it', (
      tester,
    ) async {
      await open(tester);
      await press(tester, cell(from), key);
      expect(focusOf(tester, cell(to)).hasPrimaryFocus, isTrue);
    });
  }

  testWidgets('right to left, the left arrow goes to the next day', (
    tester,
  ) async {
    await open(tester, direction: TextDirection.rtl);
    await press(tester, cell(10), left);
    expect(focusOf(tester, cell(11)).hasPrimaryFocus, isTrue);
  });

  testWidgets('from the first row, up goes to the buttons above', (
    tester,
  ) async {
    await open(tester);
    await press(tester, cell(1), up);
    final focused = tester.getRect(
      find.byWidget(primaryFocus!.context!.widget),
    );
    expect(focused.bottom, lessThanOrEqualTo(tester.getRect(cell(1)).top));
  });

  testWidgets('Tab reaches what is on a day, arrows leave it', (tester) async {
    await open(tester);
    await press(tester, cell(11), LogicalKeyboardKey.tab);
    final reached = <int>{};
    for (var i = 0; i < 80; i++) {
      for (var day = 1; day <= 31; day++) {
        if (focusOf(tester, chip(day)).hasPrimaryFocus) reached.add(day);
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    expect(reached, hasLength(31));

    await press(tester, chip(11), down);
    expect(focusOf(tester, cell(18)).hasPrimaryFocus, isTrue);
  });
}
