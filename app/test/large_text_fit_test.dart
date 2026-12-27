// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// The list title with the sync status, and the reply bar, stay whole at any
// width and text size.

import 'package:citusmail/src/core/theme/citusmail_theme.dart';
import 'package:citusmail/src/features/inbox/state/mail_controller.dart';
import 'package:citusmail/src/features/inbox/ui/list_top_bar.dart';
import 'package:citusmail/src/features/inbox/ui/mail_shell.dart';
import 'package:citusmail/src/features/inbox/ui/message_list_pane.dart';
import 'package:citusmail/src/features/reader/ui/reader_pane.dart';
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

  RenderParagraph paragraph(WidgetTester tester, Finder text) =>
      tester.renderObject<RenderParagraph>(
        find.descendant(of: text, matching: find.byType(RichText)),
      );

  for (final scale in [1.0, 1.5, 2.0]) {
    testWidgets('list title and status stay whole, text $scale', (
      tester,
    ) async {
      textSize(tester, scale);
      size(tester, 1400);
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
          .widget<MessageListPane>(find.byType(MessageListPane))
          .controller;
      const offline = OfflineState(offline: true, waiting: 1);

      for (var width = 320.0; width <= 2560; width += 20) {
        size(tester, width);
        await tester.pumpAndSettle();
        // A sync result may have replaced the state.
        controller.status.value = const SyncIdle(null);
        controller.offline.value = offline;
        await tester.pump();
        expect(tester.takeException(), isNull, reason: 'width $width');
        Finder inHeader(String text) => find.descendant(
          of: find.byType(ViewHeader),
          matching: find.text(text),
        );
        final title = paragraph(tester, inHeader('Inbox'));
        expect(
          title.size.width,
          greaterThanOrEqualTo(
            title.getMaxIntrinsicWidth(double.infinity) - 0.5,
          ),
          reason: '"Inbox" broken at width $width',
        );
        expect(
          paragraph(tester, inHeader(offline.line)).didExceedMaxLines,
          isFalse,
          reason: 'status cut at width $width',
        );
      }
    });

    testWidgets('reply buttons stay whole, text $scale', (tester) async {
      textSize(tester, scale);
      size(tester, 1400);
      final controller = MailController(app.services);
      addTearDown(controller.dispose);
      final inbox = app.store.mailboxes.inbox(
        app.store.accounts.all().single.id,
      )!;
      await tester.runAsync(
        () => controller.open(app.store.messages.byUid(inbox.id, 1)!),
      );
      await tester.pumpWidget(
        inApp(Scaffold(body: ReaderPane(controller: controller))),
      );
      await settleMail(tester);

      for (var width = 320.0; width <= 2560; width += 20) {
        size(tester, width);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'width $width');
        for (final label in ['Reply', 'Reply all', 'Forward']) {
          final text = find.text(label);
          final rect = tester.getRect(text);
          expect(rect.right, lessThanOrEqualTo(width), reason: '$label $width');
          expect(
            paragraph(tester, text).didExceedMaxLines,
            isFalse,
            reason: '"$label" cut at width $width',
          );
        }
      }
    });
  }
}
