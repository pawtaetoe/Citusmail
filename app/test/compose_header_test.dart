// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:citusmail/src/core/theme/citusmail_theme.dart';
import 'package:citusmail/src/features/compose/ui/recipient_field.dart';
import 'package:citusmail/src/features/inbox/ui/mail_shell.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/test_app.dart';

/// Many recipients, large text and the keyboard: the header scrolls with
/// the text, so the text can still be reached and typed into.
void main() {
  late TestApp app;
  setUp(() async => app = await TestApp.create());
  tearDown(() => app.dispose());

  const phone = Size(390, 844);
  const keyboard = 336.0;

  Future<void> compose(WidgetTester tester) async {
    tester.view.physicalSize = phone;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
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
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 400)),
    );
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.byTooltip('New message (C)'));
    await tester.pumpAndSettle();
    // The keyboard is up from here on.
    tester.view.viewInsets = const FakeViewPadding(bottom: keyboard);
    await tester.pumpAndSettle();
  }

  Finder field(String label) => find.descendant(
    of: find.byWidgetPredicate((w) => w is RecipientField && w.label == label),
    matching: find.byType(TextField),
  );

  Finder body() => find.ancestor(
    of: find.text('Write your message'),
    matching: find.byType(TextField),
  );

  /// Scrolls the compose page until [target] shows.
  Future<void> scrollTo(WidgetTester tester, Finder target, double by) async {
    await tester.scrollUntilVisible(
      target,
      by,
      scrollable: find
          .descendant(
            of: find.byKey(const ValueKey('compose-scroll')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
  }

  Future<void> addRecipients(WidgetTester tester, String label) async {
    for (var i = 1; i <= 12; i++) {
      await tester.enterText(field(label), 'person.number$i@example.com,');
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  Future<void> closeCompose(WidgetTester tester) async {
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Close (keeps the draft)'));
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('12 recipients at 200% text with the keyboard up: the text '
      'can still be focused and typed into', (tester) async {
    await compose(tester);
    await addRecipients(tester, 'To');
    expect(find.byTooltip('Remove person.number12@example.com'), findsOne);

    // The header is taller than the room left above the keyboard.
    final visibleBottom = phone.height - keyboard;
    expect(
      tester.getRect(find.byType(RecipientField).first).height,
      greaterThan(visibleBottom / 2),
    );

    await scrollTo(tester, body(), 100);
    await tester.tap(body());
    await tester.pumpAndSettle();
    final editable = tester.widget<EditableText>(
      find.descendant(of: body(), matching: find.byType(EditableText)),
    );
    expect(editable.focusNode.hasFocus, isTrue);

    await tester.enterText(body(), 'Hello all,\nsee you on Monday.');
    await tester.pumpAndSettle();
    expect(find.text('Hello all,\nsee you on Monday.'), findsOne);
    // What is typed shows above the keyboard.
    final rect = tester.getRect(body());
    expect(rect.top, lessThan(visibleBottom));
    expect(rect.bottom, greaterThan(0));
    expect(tester.takeException(), isNull);
    await closeCompose(tester);
  });

  testWidgets('To, Cc and Bcc full at 200% text with the keyboard up: no '
      'overflow, and the header scrolls back', (tester) async {
    await compose(tester);
    await tester.tap(find.text('Cc · Bcc'));
    await tester.pumpAndSettle();
    await addRecipients(tester, 'To');
    await addRecipients(tester, 'Cc');
    await addRecipients(tester, 'Bcc');
    expect(find.byType(RecipientField), findsNWidgets(3));

    await scrollTo(tester, body(), 100);
    await tester.tap(body());
    await tester.pumpAndSettle();
    await tester.enterText(body(), 'Typed below a long header');
    await tester.pumpAndSettle();
    expect(find.text('Typed below a long header'), findsOne);

    // Back up to the subject, past all the recipients.
    final subject = find.ancestor(
      of: find.text('Subject'),
      matching: find.byType(TextField),
    );
    await scrollTo(tester, subject, -100);
    expect(tester.getRect(subject).top, greaterThanOrEqualTo(0));
    expect(tester.takeException(), isNull);
    await closeCompose(tester);
  });
}
