// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:citusmail/src/core/theme/app_icons.dart';
import 'package:citusmail/src/core/theme/citusmail_theme.dart';
import 'package:citusmail/src/core/widgets/avatar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_fonts.dart';

/// The sender's stamp: what it prints, its colour and how big it gets.
void main() {
  setUpAll(loadAppFonts);

  Future<void> show(WidgetTester tester, Widget stamp, {double text = 1}) =>
      tester.pumpWidget(
        MaterialApp(
          theme: CitusmailTheme.light(),
          home: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(text)),
            child: Center(child: stamp),
          ),
        ),
      );

  String initials(WidgetTester tester) => tester
      .widget<Text>(
        find.descendant(of: find.byType(Avatar), matching: find.byType(Text)),
      )
      .data!;

  Color hue(WidgetTester tester) => tester
      .widget<Text>(
        find.descendant(of: find.byType(Avatar), matching: find.byType(Text)),
      )
      .style!
      .color!;

  for (final (what, name, address, expected) in [
    ('two words', 'Dave middle Wilson', 'dave@example.com', 'DW'),
    ('one word', 'alice', 'alice@example.com', 'A'),
    ('a Chinese name', '王小明', 'wang@example.com', '王'),
    ('a family emoji', '👨‍👩‍👧 Smith', 'home@example.com', '👨‍👩‍👧S'),
    ('an empty name', '', 'bob@example.com', 'B'),
    ('an address as the name', 'carol@example.com', 'carol@example.com', 'C'),
    ('nothing at all', '', '', '?'),
  ]) {
    testWidgets('initials for $what', (tester) async {
      await show(tester, Avatar(name: name, address: address));
      expect(initials(tester), expected);
    });
  }

  testWidgets('the colour follows the address, not the name or theme', (
    tester,
  ) async {
    Future<Object> painted(String name, String address) async {
      await show(tester, Avatar(name: name, address: address));
      expect(hue(tester), Colors.white);
      final paint = tester.renderObject(
        find.descendant(
          of: find.byType(Avatar),
          matching: find.byType(CustomPaint),
        ),
      );
      late Color fill;
      expect(
        paint,
        paints..something((method, arguments) {
          if (method != #drawPath) return false;
          fill = (arguments[1] as Paint).color;
          return true;
        }),
      );
      return fill;
    }

    final first = await painted('Dave', 'dave@example.com');
    expect(await painted('David W', 'DAVE@example.com'), first);
    expect(await painted('Dave', 'other@example.com'), isNot(first));
  });

  testWidgets('grows with text to 1.4 times and stays 5:6', (tester) async {
    const stamp = Avatar(name: 'Dave Wilson', address: 'dave@example.com');
    await show(tester, stamp);
    expect(tester.getSize(find.byType(Avatar)), const Size(40, 48));
    await show(tester, stamp, text: 2);
    final size = tester.getSize(find.byType(Avatar));
    expect(size.width, moreOrLessEquals(56));
    expect(size.height, moreOrLessEquals(67.2));
  });

  testWidgets('wide initials stay inside the frame', (tester) async {
    await show(
      tester,
      const Avatar(name: 'William Morris', address: 'wm@example.com'),
      text: 2,
    );
    expect(initials(tester), 'WM');
    final stamp = tester.getRect(find.byType(Avatar));
    final text = tester.getRect(find.text('WM'));
    final frame = stamp.deflate(stamp.width / 8);
    expect(frame.contains(text.topLeft), isTrue);
    expect(frame.contains(text.bottomRight), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('keeps its shape where there is less room', (tester) async {
    await show(
      tester,
      const SizedBox.square(
        dimension: 36,
        child: Avatar(name: 'Dave', address: 'dave@example.com'),
      ),
    );
    final painted = tester.getRect(
      find.descendant(
        of: find.byType(Avatar),
        matching: find.byType(CustomPaint),
      ),
    );
    expect(painted.width, moreOrLessEquals(30));
    expect(painted.height, moreOrLessEquals(36));
  });

  testWidgets('blank and selected show an icon, not initials', (tester) async {
    await show(tester, const Avatar.blank(icon: AppIcons.mail));
    expect(find.byIcon(AppIcons.mail), findsOneWidget);
    expect(find.byType(Text), findsNothing);
    await show(
      tester,
      const Avatar(name: 'Dave', address: 'd@example.com', selected: true),
    );
    expect(find.byIcon(AppIcons.done), findsOneWidget);
    expect(find.text('D'), findsNothing);
  });

  testWidgets('screen readers skip it', (tester) async {
    await show(
      tester,
      const Avatar(name: 'Dave Wilson', address: 'dave@example.com'),
    );
    expect(find.bySemanticsLabel('DW'), findsNothing);
  });
}
