// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:io';

import 'package:citusmail/src/core/theme/app_icons.dart';
import 'package:citusmail/src/core/theme/citusmail_theme.dart';
import 'package:citusmail/src/core/widgets/ui/ui.dart';
import 'package:citusmail/src/features/inbox/ui/mail_shell.dart';
import 'package:citusmail/src/features/inbox/ui/message_list_pane.dart';
import 'package:citusmail/src/features/inbox/ui/sidebar.dart';
import 'package:citusmail/src/features/inbox/ui/sidebar_account_block.dart';
import 'package:citusmail/src/features/inbox/ui/sidebar_entries.dart';
import 'package:citusmail/src/features/inbox/ui/sidebar_fold.dart';
import 'package:citusmail/src/features/reader/ui/reader_pane.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/many_accounts.dart';
import 'support/test_app.dart';

/// The sidebar's account rows: every address readable at any size, in a
/// box like the Inbox row's that holds the count and the menu.
void main() {
  late TestApp app;
  final studio = manyAccounts.first.email;

  setUpAll(() async {
    // The test font draws every letter as a square: measure the real one.
    final loader = FontLoader(CitusmailTheme.fontFamily);
    for (final f in Directory('assets/fonts/IBMPlexSans').listSync()) {
      if (f is File && f.path.endsWith('.ttf')) {
        loader.addFont(Future.value(ByteData.view(f.readAsBytesSync().buffer)));
      }
    }
    await loader.load();
  });
  setUp(() async {
    app = await TestApp.create();
    seedManyAccounts(app.store);
  });
  tearDown(() => app.dispose());

  void resize(WidgetTester tester, Size size, double text) {
    tester.view.physicalSize = size;
    tester.platformDispatcher.textScaleFactorTestValue = text;
  }

  Future<void> show(WidgetTester tester, Size size, {double text = 1}) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    resize(tester, size, text);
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

  Finder inSidebar(Finder finder) =>
      find.descendant(of: find.byType(Sidebar), matching: finder);

  Finder header(String text) => find.ancestor(
    of: inSidebar(find.text(text)),
    matching: find.byType(SidebarFoldHeader),
  );
  Finder inbox() => find
      .ancestor(
        of: inSidebar(find.text('Inbox')),
        matching: find.byType(SidebarEntry),
      )
      .first;

  /// The coloured box of a row.
  Finder boxOf(Finder row) =>
      find.descendant(of: row, matching: find.byType(Material)).first;
  Finder dotsOf(Finder row) =>
      find.descendant(of: row, matching: find.byIcon(AppIcons.moreHorizontal));
  Finder countOf(Finder row) =>
      find.descendant(of: row, matching: find.byType(SidebarCount));

  /// Every account row on screen: its text in full, its parts apart from
  /// each other and inside its box.
  void checkRows(WidgetTester tester, String at) {
    final rows = find.descendant(
      of: find.byType(SidebarAccountBlock),
      matching: find.byType(SidebarFoldHeader),
    );
    expect(rows, findsWidgets, reason: at);
    for (final element in rows.evaluate()) {
      final row = find.byElementPredicate((e) => e == element);
      final title = (element.widget as SidebarFoldHeader).title;
      final why = '$title, $at';
      final box = tester.getRect(boxOf(row));
      final dots = tester.getRect(dotsOf(row));
      final count = countOf(row).evaluate().isEmpty
          ? null
          : tester.getRect(countOf(row));
      final words = find.descendant(
        // The arrow's tooltip comes first.
        of: find.descendant(of: row, matching: find.byType(Tooltip)).at(1),
        matching: find.byType(RichText),
      );
      final text = tester.renderObject<RenderParagraph>(words);
      final rect = tester.getRect(words);
      final letter = text.textScaler.scale(14);
      expect(text.didExceedMaxLines, isFalse, reason: why);
      // No sliver of a line: room for ten letters or so.
      expect(text.constraints.maxWidth, greaterThan(6 * letter), reason: why);
      for (final part in [rect, ?count, dots]) {
        expect(box.expandToInclude(part), box, reason: '$why: $part');
      }
      expect(rect.overlaps(dots), isFalse, reason: why);
      if (count == null) continue;
      expect(rect.overlaps(count), isFalse, reason: why);
      // Clear of the menu button, its focus ring included.
      final button = tester.getRect(
        find.descendant(of: row, matching: find.byType(CitusFocusRing)).last,
      );
      const ring = CitusTokens.ringOffset + CitusTokens.ringWidth;
      expect(count.overlaps(button.inflate(ring)), isFalse, reason: why);
    }
  }

  for (final text in [1.0, 1.3, 1.6, 2.0]) {
    testWidgets(
      'every width from 320 to 2560 at ${(text * 100).round()}% text',
      (tester) async {
        await show(tester, const Size(320, 900), text: text);
        final widths = [
          for (var w = 320.0; w <= 2560; w += 40) w,
          // Each side of where the layout changes.
          for (final edge in [MailShell.mediumWidth, MailShell.wideWidth]) ...[
            edge - 1,
            edge,
          ],
        ]..sort();
        double? before;
        var last = 0.0;
        for (final width in widths) {
          for (final height in [900.0, 480.0]) {
            final at = '$width x $height, text $text';
            resize(tester, Size(width, height), text);
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 400));
            if (find.byType(Sidebar).evaluate().isEmpty) {
              final tab = width < MailShell.mediumWidth;
              await tester.tap(
                tab ? find.text('Folders') : find.byTooltip('Folders'),
              );
              await tester.pump();
              await tester.pump(const Duration(milliseconds: 400));
            }
            expect(tester.takeException(), isNull, reason: at);
            await tester.ensureVisible(header(studio));
            await tester.pump();
            checkRows(tester, at);
          }
          if (width < MailShell.wideWidth) continue;
          final sidebar = tester.getSize(find.byType(Sidebar)).width;
          final list = tester.getSize(find.byType(MessageListPane)).width;
          final reader = tester.getSize(find.byType(ReaderPane)).width;
          expect(list, greaterThanOrEqualTo(360), reason: '$width');
          expect(sidebar, lessThanOrEqualTo(list), reason: '$width');
          expect(reader, greaterThanOrEqualTo(sidebar), reason: '$width');
          // Grows smoothly: never by more than the window did.
          if (before != null) {
            expect(
              sidebar - before,
              inInclusiveRange(0, width - last),
              reason: '$width',
            );
          }
          before = sidebar;
          last = width;
        }
      },
    );
  }

  testWidgets('two accounts named alike are told apart by their domain', (
    tester,
  ) async {
    await show(tester, const Size(1440, 900));
    for (final (:email, name: _, unread: _) in manyAccounts.take(2)) {
      final text = tester.renderObject<RenderParagraph>(
        find.descendant(
          of: inSidebar(find.text(email)),
          matching: find.byType(RichText),
        ),
      );
      final plain = text.text.toPlainText(includeSemanticsLabels: false);
      double lineOf(int from, int to) {
        final boxes = text.getBoxesForSelection(
          TextSelection(baseOffset: from, extentOffset: to),
        );
        return {for (final b in boxes) b.top}.single;
      }

      // The name on one line, the domain whole on the next.
      final at = plain.indexOf('@');
      expect(lineOf(at, plain.length), greaterThan(lineOf(0, at - 1)));
    }
  });

  testWidgets('an account shown by its name also shows its address', (
    tester,
  ) async {
    await show(tester, const Size(1440, 900));
    final row = header('Sam Fairweather');
    expect(
      find.descendant(of: row, matching: find.text('office@example.org')),
      findsOneWidget,
    );
  });

  testWidgets('the full address: in the tooltip and for screen readers', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await show(tester, const Size(1440, 900));
    for (final (:email, :name, unread: _) in manyAccounts) {
      expect(
        inSidebar(find.byTooltip(name == null ? email : '$name <$email>')),
        findsOneWidget,
      );
      final spoken = name == null ? email : '$name, $email';
      expect(
        find.semantics.byLabel('Inbox of $spoken'),
        findsOne,
        reason: email,
      );
      expect(
        inSidebar(find.byTooltip('Show folders of $spoken')),
        findsOneWidget,
      );
    }
    semantics.dispose();
  });

  testWidgets('screen readers: each menu names its account, and the Inbox '
      'count says unread', (tester) async {
    final semantics = tester.ensureSemantics();
    await show(tester, const Size(1440, 900));
    // The menu is a button of its own, not part of the header's.
    for (final account in app.store.accounts.all()) {
      expect(
        find.semantics.byPredicate(
          (node) => node.tooltip == 'Options for ${account.email}',
        ),
        findsOne,
      );
    }
    // The whole number (over 2,000 seeded), not the "999+" on screen.
    expect(
      tester.getSemantics(inbox()).getSemanticsData().label,
      matches(RegExp(r'^Inbox\n2\d{3} unread$')),
    );
    semantics.dispose();
  });

  testWidgets('an account row has the Inbox row\'s box, holding its menu', (
    tester,
  ) async {
    await show(tester, const Size(1440, 900));
    final account = header(studio);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);

    void same(String state) {
      final row = tester.getRect(boxOf(account));
      final other = tester.getRect(boxOf(inbox()));
      expect(row.left, other.left, reason: state);
      expect(row.right, other.right, reason: state);
      expect(
        tester.widget<Material>(boxOf(account)).borderRadius,
        tester.widget<Material>(boxOf(inbox())).borderRadius,
        reason: state,
      );
      // First and last thing in each: as far from the edge.
      final icon = tester.getRect(
        find.descendant(of: inbox(), matching: find.byType(Icon)),
      );
      final arrow = tester.getRect(
        find.descendant(of: account, matching: find.byIcon(AppIcons.expand)),
      );
      expect(arrow.left - row.left, icon.left - other.left, reason: state);
      expect(
        row.right - tester.getRect(dotsOf(account)).right,
        other.right - tester.getRect(countOf(inbox())).right,
        reason: state,
      );
    }

    same('rest');
    // The Inbox is the selected row at the start.
    await mouse.moveTo(tester.getCenter(account));
    await tester.pumpAndSettle();
    same('hover');
    Focus.of(tester.element(inSidebar(find.text(studio)))).requestFocus();
    await tester.pumpAndSettle();
    same('focus');
  });

  testWidgets('hover fills the row, also over its menu', (tester) async {
    await show(tester, const Size(1440, 900));
    final account = header(studio);
    final hover = CitusmailTheme.light().extension<SidebarColors>()!.hover;
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    for (final target in [inSidebar(find.text(studio)), dotsOf(account)]) {
      await mouse.moveTo(tester.getCenter(target));
      await tester.pumpAndSettle();
      expect(
        Material.of(
          tester.element(
            find
                .descendant(of: boxOf(account), matching: find.byType(InkWell))
                .first,
          ),
        ),
        paints..rrect(color: hover),
      );
    }
  });

  testWidgets('the menu opens by touch and keyboard, without folding', (
    tester,
  ) async {
    await show(tester, const Size(1440, 900));
    final account = header(studio);
    await tester.tap(dotsOf(account));
    await tester.pumpAndSettle();
    expect(find.text('Remove account'), findsOneWidget);
    expect(tester.widget<SidebarFoldHeader>(account).open, isFalse);
    await tester.tapAt(const Offset(1400, 880));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pumpAndSettle();
    expect(find.text('Remove account'), findsNothing);

    // Tab goes from the row to its arrow, then its menu.
    Focus.of(tester.element(inSidebar(find.text(studio)))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('Remove account'), findsOneWidget);
    expect(tester.widget<SidebarFoldHeader>(account).open, isFalse);
  });
}
