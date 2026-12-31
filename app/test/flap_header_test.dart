// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// The envelope "flap" headers at narrow widths and large text.

import 'package:citusmail/src/core/text/mail_text.dart';
import 'package:citusmail/src/core/theme/citusmail_theme.dart';
import 'package:citusmail/src/core/widgets/flap.dart';
import 'package:citusmail/src/features/inbox/state/mail_controller.dart';
import 'package:citusmail/src/features/inbox/ui/mail_shell.dart';
import 'package:citusmail/src/features/reader/ui/reader_pane.dart';
import 'package:flutter/material.dart';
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

  void view(WidgetTester tester, double width, {double scale = 1}) {
    tester.view.physicalSize = Size(width, 800);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(tester.view.reset);
  }

  Widget inApp(Widget home) =>
      MaterialApp(theme: CitusmailTheme.light(), home: home);

  testWidgets('the phone header fits 320 wide with 200% text', (tester) async {
    view(tester, 320, scale: 2);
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
    // The header's flap; the tab notch is a smaller one.
    expect(
      find.byWidgetPredicate((w) => w is Flap && w.depth == 16),
      findsOneWidget,
    );
    expect(find.text('Search mail'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the date drops below the name under 520', (tester) async {
    view(tester, 700);
    final controller = MailController(app.services);
    addTearDown(controller.dispose);
    final inbox = app.store.mailboxes.inbox(
      app.store.accounts.all().single.id,
    )!;
    final message = app.store.messages.byUid(inbox.id, 1)!;
    await tester.runAsync(() => controller.open(message));
    await tester.pumpWidget(
      inApp(Scaffold(body: ReaderPane(controller: controller))),
    );
    await settleMail(tester);
    final name = find.text(MailText.sender(message));
    final date = find.text(
      MailText.fullDate(
        tester.element(find.byType(ReaderPane)),
        message.sentAt ?? message.receivedAt,
      ),
    );
    expect(find.byType(Flap), findsOneWidget);
    expect(tester.getTopLeft(date).dy, lessThan(tester.getBottomLeft(name).dy));

    view(tester, 390);
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(date).dy,
      greaterThanOrEqualTo(tester.getBottomLeft(name).dy),
    );
    expect(tester.takeException(), isNull);
  });
}
