// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:citusmail/src/core/theme/citusmail_theme.dart';
import 'package:citusmail/src/features/inbox/ui/command_bar.dart';
import 'package:citusmail/src/features/inbox/ui/mail_shell.dart';
import 'package:citusmail/src/features/inbox/ui/message_list_pane.dart';
import 'package:citusmail/src/features/inbox/ui/selection_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/test_app.dart';

/// The bars around the message list grow with large text instead of
/// clipping it, and keep their height at normal size.
void main() {
  late TestApp app;

  setUp(() async => app = await TestApp.create());
  tearDown(() => app.dispose());

  Future<void> show(WidgetTester tester, Size size, {double text = 1}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      MaterialApp(
        theme: CitusmailTheme.light(),
        home: MailShell(
          notifications: false,
          services: app.services,
          onAddAccount: () {},
          onAccountsChanged: () {},
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 400)),
    );
    await tester.pump(const Duration(milliseconds: 200));
  }

  /// Every line of text in [area] has the height its words need.
  void expectNoClippedText(WidgetTester tester, Finder area) {
    final texts = find.descendant(of: area, matching: find.byType(RichText));
    expect(texts, findsWidgets);
    for (final element in texts.evaluate()) {
      final paragraph = element.renderObject! as RenderParagraph;
      final needs = paragraph.getMinIntrinsicHeight(paragraph.size.width);
      expect(
        paragraph.size.height,
        greaterThanOrEqualTo(needs - 0.5),
        reason: paragraph.text.toPlainText(),
      );
    }
  }

  /// The bar holding [text] in the list pane (the nearest box around it
  /// that sets a minimum height).
  Finder barOf(String text) => find
      .ancestor(
        of: find.descendant(
          of: find.byType(MessageListPane),
          matching: find.text(text),
        ),
        matching: find.byWidgetPredicate(
          (w) => w is ConstrainedBox && w.constraints.minHeight >= 48,
        ),
      )
      .first;

  Finder selectFrom(String sender) => find.byWidgetPredicate(
    (w) => w is Semantics && w.properties.label == 'Select $sender',
  );

  testWidgets('normal text: the header and selection bar stay 48 high', (
    tester,
  ) async {
    await show(tester, const Size(1400, 900));
    expect(tester.getSize(barOf('Inbox')).height, 48);
    await tester.tap(selectFrom('Carol'));
    await tester.pump();
    expect(tester.getSize(barOf('1 selected')).height, 48);
  });

  testWidgets('large text: the header and selection bar show it whole', (
    tester,
  ) async {
    await show(tester, const Size(1400, 900), text: 2);
    expect(tester.takeException(), isNull);
    expectNoClippedText(tester, barOf('Inbox'));

    await tester.tap(selectFrom('Carol'));
    await tester.pump();
    expect(tester.takeException(), isNull);
    final bar = barOf('1 selected');
    expectNoClippedText(tester, bar);
    // The count stays on one line, so the list below doesn't jump.
    final count = tester.renderObject<RenderParagraph>(
      find.descendant(
        of: find.text('1 selected'),
        matching: find.byType(RichText),
      ),
    );
    expect(
      count.size.height,
      count.getMinIntrinsicHeight(double.infinity),
      reason: 'one line',
    );
    expect(tester.getSize(bar).height, greaterThanOrEqualTo(48));
  });

  testWidgets('large text on a phone: the selection controls grow', (
    tester,
  ) async {
    // Tall enough for Carol's row to clear the bottom bar.
    await show(tester, const Size(400, 1000), text: 2);
    await tester.tap(selectFrom('Carol'));
    await tester.pump();
    expect(tester.takeException(), isNull);
    final controls = find.byType(MessageSelectionControls);
    expect(controls, findsOneWidget);
    expectNoClippedText(tester, controls);
    expect(tester.getSize(controls).height, greaterThanOrEqualTo(60));
  });

  testWidgets('large text: the command rows grow', (tester) async {
    await show(tester, const Size(1400, 900), text: 2);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    final rows = find.descendant(
      of: find.byType(CommandBarDialog),
      matching: find.byWidgetPredicate(
        (w) => w is Semantics && w.properties.role == SemanticsRole.listItem,
      ),
    );
    expect(rows, findsWidgets);
    for (final row in rows.evaluate()) {
      expectNoClippedText(tester, find.byElementPredicate((e) => e == row));
    }
    expect(tester.getSize(rows.first).height, greaterThan(40));
  });
}
