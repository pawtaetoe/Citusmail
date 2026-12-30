// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:citusmail/src/core/theme/app_icons.dart';
import 'package:citusmail/src/core/theme/citusmail_theme.dart';
import 'package:citusmail/src/core/widgets/ui/ui.dart';
import 'package:citusmail/src/features/compose/ui/compose_page.dart';
import 'package:citusmail/src/features/inbox/ui/mail_shell.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/test_app.dart';

/// The compose toolbar's toggles say what they are where there is room.
void main() {
  late TestApp app;
  setUp(() async => app = await TestApp.create());
  tearDown(() => app.dispose());

  Future<void> compose(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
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
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 400)),
    );
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.byTooltip('New message (C)'));
    await tester.pumpAndSettle();
  }

  testWidgets('desktop: "Receipt" and "Remind me" are labelled, and fill in '
      'when on', (tester) async {
    await compose(tester, const Size(1400, 900));
    expect(find.text('Receipt'), findsOneWidget);
    expect(find.text('Remind me'), findsOneWidget);
    expect(find.text('Cc · Bcc'), findsOneWidget);
    await tester.tap(find.text('Receipt'));
    await tester.pump();
    expect(find.byIcon(AppIcons.receiptOn), findsOneWidget);
    expect(
      find.byTooltip('Read receipt requested (tap to cancel)'),
      findsOneWidget,
    );
    await tester.tap(find.byTooltip('Close (keeps the draft)'));
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('phone: Discard is in the menu, and still asks', (tester) async {
    await compose(tester, const Size(360, 800));
    expect(find.byTooltip('Discard'), findsNothing);
    await tester.tap(find.byTooltip('More').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    expect(find.text('Discard this draft?'), findsOneWidget);
    expect(find.text('This can\'t be undone.'), findsOneWidget);
    expect(
      tester
          .widget<CitusButton>(find.widgetWithText(CitusButton, 'Discard'))
          .variant,
      CitusButtonVariant.destructive,
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Discard'));
    await tester.pumpAndSettle();
    expect(find.byType(ComposePage), findsNothing);
  });

  testWidgets('a long subject wraps, and Enter or a paste never breaks it', (
    tester,
  ) async {
    await compose(tester, const Size(400, 860));
    final subject = find.widgetWithText(TextField, 'Subject');
    final height = tester.getSize(subject).height;
    await tester.enterText(subject, 'The plan\r\nfor ${'the courtyard ' * 6}');
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await tester.pump();
    final field = tester.widget<TextField>(
      find.byWidgetPredicate(
        (w) =>
            w is TextField &&
            (w.controller?.text.startsWith('The plan for') ?? false),
      ),
    );
    expect(field.controller!.text, isNot(contains('\n')));
    expect(field.keyboardType, TextInputType.text);
    expect(
      tester.getSize(find.byWidget(field)).height,
      greaterThan(height * 1.5),
    );
    await tester.tap(find.byTooltip('Close (keeps the draft)'));
    await tester.pump(const Duration(seconds: 1));
  });

  final to = find.descendant(
    of: find.byKey(const ValueKey('recipient-input')),
    matching: find.byType(TextField),
  );
  final question = find.text('Close with an unfinished address?');
  for (final (way, close) in <(String, Future<void> Function(WidgetTester))>[
    (
      'the X',
      (tester) => tester.tap(find.byTooltip('Close (keeps the draft)')),
    ),
    ('Back', (tester) => tester.binding.handlePopRoute()),
    ('Esc', (tester) => tester.sendKeyEvent(LogicalKeyboardKey.escape)),
  ]) {
    testWidgets('$way asks before an unfinished address is lost', (
      tester,
    ) async {
      await compose(tester, const Size(400, 860));
      await tester.enterText(to, 'maya@');
      await tester.pump(const Duration(seconds: 1));
      await close(tester);
      await tester.pumpAndSettle();
      expect(question, findsOneWidget);
      await tester.tap(find.text('Keep writing'));
      await tester.pumpAndSettle();
      expect(find.text('maya@'), findsOneWidget);
      await close(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.byType(ComposePage), findsNothing);
    });

    testWidgets('$way asks nothing about a whole address', (tester) async {
      await compose(tester, const Size(400, 860));
      await tester.enterText(to, 'maya@example.com');
      await tester.pump(const Duration(seconds: 1));
      await close(tester);
      await tester.pumpAndSettle();
      expect(question, findsNothing);
      expect(find.byType(ComposePage), findsNothing);
    });
  }

  testWidgets('phone: the toggles stay icons', (tester) async {
    await compose(tester, const Size(400, 860));
    expect(find.text('Receipt'), findsNothing);
    expect(find.text('Remind me'), findsNothing);
    expect(find.byTooltip('Ask for a read receipt'), findsOneWidget);
    expect(find.byKey(const ValueKey('compose-follow-up')), findsOneWidget);
    await tester.tap(find.byTooltip('Close (keeps the draft)'));
    await tester.pump(const Duration(seconds: 1));
  });
}
