// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:citusmail/src/core/theme/citusmail_theme.dart';
import 'package:citusmail/src/core/widgets/flap.dart';
import 'package:citusmail/src/features/inbox/state/mail_location.dart';
import 'package:citusmail/src/features/inbox/ui/mail_shell.dart';
import 'package:citusmail/src/features/inbox/ui/message_tile.dart';
import 'package:citusmail/src/features/inbox/ui/outbox_tile.dart';
import 'package:citusmail/src/features/inbox/ui/phone_home.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';

import 'support/app_fonts.dart';
import 'support/settle.dart';
import 'support/test_app.dart';

/// Phones: the tab bar and the room New message leaves under the lists.
void main() {
  const small = [Size(340, 420), Size(360, 640)];
  const labels = ['Inbox', 'Pins', 'Calendar', 'Tools', 'Folders'];

  late TestApp app;
  setUpAll(loadAppFonts);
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
    await settleMail(tester);
  }

  Finder inBar(Finder matching) =>
      find.descendant(of: find.byType(NavigationBar), matching: matching);

  // Scrolls to the end: no row may reach under the button.
  Future<void> expectEndClear(
    WidgetTester tester,
    Finder rows, {
    Type view = CustomScrollView,
  }) async {
    // Rows are lazy: a short screen may build none before scrolling.
    final list = tester.state<ScrollableState>(
      find
          .descendant(of: find.byType(view), matching: find.byType(Scrollable))
          .first,
    );
    for (var i = 0; i < 5; i++) {
      list.position.jumpTo(list.position.maxScrollExtent);
      await tester.pump();
    }
    await tester.pumpAndSettle();
    final button = tester.getRect(find.byType(FloatingActionButton));
    expect(rows, findsWidgets);
    expect(tester.getRect(rows.last).bottom, lessThanOrEqualTo(button.top));
  }

  for (final size in [const Size(320, 640), ...small]) {
    testWidgets('tabs at 200% text: labels grow to 1.3 times or what fits, '
        '$size', (tester) async {
      await show(tester, size, text: 2);
      for (final label in labels) {
        await tester.tap(inBar(find.text(label)));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: label);
        for (final l in labels) {
          final scaled = MediaQuery.textScalerOf(
            tester.element(inBar(find.text(l))),
          ).scale(10);
          // Never below its own size at 100%.
          expect(scaled, inInclusiveRange(10, 13.01), reason: l);
          expect(
            tester.widget<Text>(inBar(find.text(l))).style?.fontSize ??
                DefaultTextStyle.of(tester.element(inBar(find.text(l))))
                    .style
                    .fontSize,
            14,
            reason: l,
          );
          expect(
            tester.getSize(inBar(find.text(l))).height,
            tester.getSize(inBar(find.text('Pins'))).height,
            reason: '$l: one line',
          );
        }
      }
    });
  }

  for (final size in small) {
    testWidgets('the last row scrolls clear of New message, $size', (
      tester,
    ) async {
      // A short screen may end below the last row: look above the top too.
      final tiles = find.byType(MessageTile, skipOffstage: false);
      for (final text in [1.0, 2.0]) {
        await show(tester, size, text: text);
        await expectEndClear(tester, tiles);
        // A flat list ends with a footer under the rows.
        await tester.tap(inBar(find.text('Pins')));
        await tester.pumpAndSettle();
        await expectEndClear(tester, tiles);
        await tester.tap(inBar(find.text('Inbox')));
        await tester.pumpAndSettle();
      }
    });
  }

  testWidgets('the Outbox ends above New message', (tester) async {
    final account = app.store.accounts.all().single.id;
    for (var i = 0; i < 8; i++) {
      app.store.outbox.enqueue(
        account,
        SendAction(from: 'alice@citusmail.test', recipients: ['bob@x.example']),
        data: MessageBuilder()
            .build(
              OutgoingMessage(
                from: const MailAddress(
                  localPart: 'alice',
                  domain: 'citusmail.test',
                ),
                to: const [MailAddress(localPart: 'bob', domain: 'x.example')],
                subject: 'Waiting $i',
                textBody: 'x',
              ),
            )
            .bytes,
      );
    }
    await show(tester, small.last);
    tester
        .widget<PhoneHome>(find.byType(PhoneHome))
        .controller
        .goTo(const OutboxLocation());
    await tester.pumpAndSettle();
    await expectEndClear(tester, find.byType(OutboxTile), view: ListView);
  });

  testWidgets('the current tab has the V notch over it, no pill', (
    tester,
  ) async {
    await show(tester, const Size(390, 844));
    for (final label in ['Pins', 'Folders', 'Inbox']) {
      await tester.tap(inBar(find.text(label)));
      await tester.pumpAndSettle();
      final notch = tester.getRect(
        find.byWidgetPredicate((w) => w is Flap && w.depth == 8),
      );
      expect(
        notch.center.dx,
        closeTo(tester.getCenter(inBar(find.text(label))).dx, 0.5),
      );
      expect(notch.top, tester.getTopLeft(find.byType(NavigationBar)).dy);
    }
    final theme = CitusmailTheme.light().navigationBarTheme;
    expect(theme.indicatorColor, Colors.transparent);
  });
}
