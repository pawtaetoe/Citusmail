// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// The peek's actions and the undo notice never break inside a word, at any
// width and text size.

import 'package:citusmail/src/core/theme/citusmail_theme.dart';
import 'package:citusmail/src/features/inbox/state/mail_controller.dart';
import 'package:citusmail/src/features/inbox/ui/mail_shell.dart';
import 'package:citusmail/src/features/inbox/ui/message_list_pane.dart';
import 'package:citusmail/src/features/inbox/ui/peek.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_fonts.dart';
import 'support/settle.dart';
import 'support/test_app.dart';

void main() {
  late TestApp app;
  // Real letter widths.
  setUpAll(loadAppFonts);
  setUp(() async => app = await TestApp.create());
  tearDown(() => app.dispose());

  void size(WidgetTester tester, double width) {
    tester.view.physicalSize = Size(width, 900);
    tester.view.devicePixelRatio = 1;
  }

  void textSize(WidgetTester tester, double scale) {
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(tester.view.reset);
  }

  Widget inApp(Widget home) =>
      MaterialApp(theme: CitusmailTheme.light(), home: home);

  void expectWholeWords(WidgetTester tester, Finder text, String reason) {
    final paragraph = tester.renderObject<RenderParagraph>(
      find.descendant(of: text, matching: find.byType(RichText)),
    );
    expect(paragraph.didExceedMaxLines, isFalse, reason: 'cut: $reason');
    for (final word in RegExp(
      r'\S+',
    ).allMatches(paragraph.text.toPlainText())) {
      final lines = paragraph.getBoxesForSelection(
        TextSelection(baseOffset: word.start, extentOffset: word.end),
      );
      expect(
        {for (final box in lines) box.top},
        hasLength(1),
        reason: '"${word[0]}" broken: $reason',
      );
    }
  }

  final widths = [
    for (var width = 320.0; width <= 2560; width += 40) width,
    390.0,
    719.0,
    720.0,
    1099.0,
    1100.0,
  ];

  for (final scale in [1.0, 1.3, 1.6, 2.0]) {
    testWidgets('peek actions keep whole words, text $scale', (tester) async {
      textSize(tester, scale);
      size(tester, 390);
      final controller = MailController(app.services);
      addTearDown(controller.dispose);
      final inbox = app.store.mailboxes.inbox(
        app.store.accounts.all().single.id,
      )!;
      await tester.pumpWidget(
        inApp(
          Scaffold(
            body: PeekCard(
              controller: controller,
              message: app.store.messages.byUid(inbox.id, 1)!,
            ),
          ),
        ),
      );
      await settleMail(tester);

      for (final width in widths) {
        size(tester, width);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'width $width');
        for (final label in [
          'Open',
          'Select',
          'Archive',
          'Pin',
          'Mark unread',
        ]) {
          final text = find.text(label);
          if (label == 'Mark unread' && text.evaluate().isEmpty) {
            expectWholeWords(tester, find.text('Mark read'), 'width $width');
            continue;
          }
          expectWholeWords(tester, text, 'width $width');
          expect(tester.getRect(text).right, lessThanOrEqualTo(width));
        }
      }
    });

    testWidgets('undo notice keeps whole words, text $scale', (tester) async {
      textSize(tester, scale);
      size(tester, 390);
      await tester.pumpWidget(
        inApp(
          MailShell(
            notifications: false,
            services: app.services,
            onAddAccount: () {},
            onAccountsChanged: () {},
          ),
        ),
      );
      await settleMail(tester);
      final controller = tester
          .widget<MessageListPane>(find.byType(MessageListPane).first)
          .controller;
      const notice = 'Snoozed until Tomorrow 8:00 AM';

      for (final width in widths) {
        size(tester, width);
        await tester.pumpAndSettle();
        // Shown anew: its layout is chosen when it is made.
        controller.onNotice!(notice, undo: () {});
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'width $width');
        expectWholeWords(tester, find.text(notice), 'width $width');
        expectWholeWords(tester, find.text('Undo'), 'width $width');
        ScaffoldMessenger.of(tester.element(find.byType(MessageListPane).first))
            .removeCurrentSnackBar();
        await tester.pump();
      }
    });
  }
}
