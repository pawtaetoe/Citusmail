// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Filters beside the search: sender, unread, attachments and date, alone
// or with typed text.

import 'package:citusmail/src/core/text/mail_text.dart';
import 'package:citusmail/src/core/theme/citusmail_theme.dart';
import 'package:citusmail/src/features/inbox/state/mail_controller.dart';
import 'package:citusmail/src/features/inbox/state/mail_location.dart';
import 'package:citusmail/src/features/inbox/ui/mail_shell.dart';
import 'package:citusmail/src/features/inbox/ui/message_list_pane.dart';
import 'package:citusmail/src/features/inbox/ui/message_tile.dart';
import 'package:citusmail/src/features/inbox/ui/search_filter_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_fonts.dart';
import 'support/test_app.dart';

void main() {
  // Real letter widths, for the width and text size sweep.
  setUpAll(loadAppFonts);

  group('choices', () {
    final now = DateTime(2026, 12, 19, 15);

    test('no choice filters nothing', () {
      const none = SearchChoices();
      expect(none.isEmpty, isTrue);
      expect(none.filtersAt(now).isEmpty, isTrue);
    });

    test('each period counts back from now', () {
      SearchChoices period(SearchPeriod p) =>
          const SearchChoices().withPeriod(p);
      expect(
        period(SearchPeriod.week).filtersAt(now).after,
        DateTime(2026, 12, 12, 15),
      );
      expect(
        period(SearchPeriod.month).filtersAt(now).after,
        DateTime(2026, 11, 19, 15),
      );
      expect(
        period(SearchPeriod.year).filtersAt(now).after,
        DateTime(2025, 12, 19),
      );
      final older = period(SearchPeriod.olderThanYear).filtersAt(now);
      expect(older.after, isNull);
      expect(older.before, DateTime(2025, 12, 19));
    });

    test('choices combine, and a search with them is another place', () {
      final all = const SearchChoices()
          .withFrom('carol')
          .withUnread(true)
          .withAttachment(true)
          .withPeriod(SearchPeriod.week);
      final filters = all.filtersAt(now);
      expect(filters.from, 'carol');
      expect(filters.unread, isTrue);
      expect(filters.hasAttachment, isTrue);
      expect(
        SearchLocation('lunch', choices: all),
        isNot(const SearchLocation('lunch')),
      );
      expect(all.withUnread(false).unread, isFalse);
      expect(all.withFrom(null).from, isNull);
    });
  });

  group('filter bar', () {
    late TestApp app;
    setUp(() async => app = await TestApp.create());
    tearDown(() => app.dispose());

    Future<MailController> show(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1400, 900);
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
      return tester
          .widget<MessageListPane>(find.byType(MessageListPane))
          .controller;
    }

    Future<void> search(WidgetTester tester, String text) async {
      await tester.enterText(find.byType(TextField), text);
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump();
    }

    Future<void> tapText(WidgetTester tester, String text) async {
      // The chip row scrolls sideways in a narrow pane.
      await tester.ensureVisible(find.text(text));
      await tester.tap(find.text(text));
      await tester.pumpAndSettle();
    }

    testWidgets('hidden until searching', (tester) async {
      await show(tester);
      expect(find.text('Unread'), findsNothing);
      await tester.tap(find.byType(TextField));
      await tester.pump();
      expect(find.text('Unread'), findsOneWidget);
      expect(find.text('Has attachment'), findsOneWidget);
    });

    testWidgets('a filter alone searches, then joins typed text', (
      tester,
    ) async {
      final controller = await show(tester);
      await tester.tap(find.byType(TextField));
      await tester.pump();
      await tapText(tester, 'Unread');
      expect(
        controller.location.value,
        SearchLocation('', choices: const SearchChoices().withUnread(true)),
      );
      expect(find.text('Lunch?'), findsOneWidget);
      expect(find.text('Keep this', skipOffstage: false), findsNothing);

      await search(tester, 'keep');
      expect(find.text('No messages found.'), findsOneWidget);
      await tapText(tester, 'Unread');
      expect(find.text('Keep this'), findsOneWidget);
    });

    testWidgets('mail from a sender, by name', (tester) async {
      final controller = await show(tester);
      await search(tester, 'lunch');
      await tapText(tester, 'From…');
      await tester.enterText(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.byType(TextField),
        ),
        'Carol',
      );
      await tapText(tester, 'Show');
      expect(find.text('From Carol'), findsOneWidget);
      expect(find.text('Lunch?'), findsOneWidget);

      controller.search('there');
      await tester.pumpAndSettle();
      expect(find.text('No messages found.'), findsOneWidget);

      await tester.ensureVisible(find.byTooltip('Any sender'));
      await tester.tap(find.byTooltip('Any sender'));
      await tester.pumpAndSettle();
      expect(find.text('Hello there'), findsOneWidget);
    });

    testWidgets('has attachment combines with other filters', (tester) async {
      final controller = await show(tester);
      await search(tester, 'parcel');
      expect(find.text('Your parcel'), findsOneWidget);
      await tapText(tester, 'Has attachment');
      expect(find.text('No messages found.'), findsOneWidget);
      await tapText(tester, 'Unread');
      final at = controller.location.value as SearchLocation;
      expect(at.choices.hasAttachment && at.choices.unread, isTrue);
      expect(at.text, 'parcel');
    });

    testWidgets('a date from the menu, and cleared', (tester) async {
      final controller = await show(tester);
      await search(tester, 'parcel');
      await tapText(tester, 'Any time');
      await tapText(tester, 'Older than a year');
      expect(
        (controller.location.value as SearchLocation).choices.period,
        SearchPeriod.olderThanYear,
      );
      await tester.ensureVisible(find.byTooltip('Any time'));
      await tester.tap(find.byTooltip('Any time'));
      await tester.pumpAndSettle();
      expect(
        (controller.location.value as SearchLocation).choices.period,
        isNull,
      );
    });

    testWidgets('clearing the search drops the filters', (tester) async {
      final controller = await show(tester);
      await search(tester, 'parcel');
      await tapText(tester, 'Unread');
      await tester.tap(find.byTooltip('Clear search'));
      await tester.pumpAndSettle();
      expect(controller.location.value, const InboxLocation());
      await search(tester, 'parcel');
      expect(controller.location.value, const SearchLocation('parcel'));
    });

    testWidgets('clearing a search goes back to where it began', (
      tester,
    ) async {
      final controller = await show(tester);
      final account = controller.accounts.first;
      final folder = controller
          .sidebarFoldersOf(account)
          .map((f) => f.$1)
          .nonNulls
          .firstWhere((m) => !m.isInbox);
      final began = FolderLocation(folder.id, account.id);
      controller.goTo(began);
      await tester.pumpAndSettle();
      await search(tester, 'parcel');
      // A second search, still from the folder.
      await search(tester, 'hello');
      await tester.tap(find.byTooltip('Clear search'));
      await tester.pumpAndSettle();
      expect(controller.location.value, began);

      await search(tester, 'parcel');
      await tester.tap(find.byTooltip('Back to ${MailText.folder(folder)}'));
      await tester.pumpAndSettle();
      expect(controller.location.value, began);

      // Emptying the field.
      await search(tester, 'parcel');
      await search(tester, '');
      expect(controller.location.value, began);
    });

    testWidgets('phone: Back from a search goes to its folder, on its tab', (
      tester,
    ) async {
      final controller = await show(tester);
      tester.view.physicalSize = const Size(390, 844);
      await tester.pumpAndSettle();
      final account = controller.accounts.first;
      final folder = controller
          .sidebarFoldersOf(account)
          .map((f) => f.$1)
          .nonNulls
          .firstWhere((m) => !m.isInbox);
      final began = FolderLocation(folder.id, account.id);
      controller.goTo(began);
      await tester.pumpAndSettle();
      controller.search('parcel');
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(controller.location.value, began);
      // Back again: the Folders tab, where the folder was opened.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(controller.location.value, const InboxLocation());
      expect(find.text('Add account'), findsOneWidget);
    });

    testWidgets('results name their folder; the inbox does not', (
      tester,
    ) async {
      await show(tester);
      expect(
        tester
            .widgetList<MessageTile>(find.byType(MessageTile))
            .every((t) => t.folder == null),
        isTrue,
      );
      await search(tester, 'parcel');
      final row = tester.widget<MessageTile>(
        find.ancestor(
          of: find.text('Your parcel'),
          matching: find.byType(MessageTile),
        ),
      );
      expect(row.folder, 'Inbox');
      expect(
        find.descendant(of: find.byWidget(row), matching: find.text('Inbox')),
        findsOneWidget,
      );
    });

    String typed(WidgetTester tester) =>
        tester.widget<TextField>(find.byType(TextField)).controller!.text;

    bool fieldFocused(WidgetTester tester) => tester
        .widget<TextField>(find.byType(TextField))
        .focusNode!
        .hasPrimaryFocus;

    Future<void> type(WidgetTester tester, String text) async {
      await tester.enterText(find.byType(TextField), text);
      await tester.pump();
    }

    for (final (name, choose) in <(String, List<String>)>[
      ('Unread', ['Unread']),
      ('Has attachment', ['Has attachment']),
      ('a date', ['Any time', 'Older than a year']),
    ]) {
      testWidgets('$name searches the words not yet submitted', (tester) async {
        final controller = await show(tester);
        await type(tester, ' parcel ');
        for (final label in choose) {
          await tapText(tester, label);
        }
        final at = controller.location.value as SearchLocation;
        expect(at.text, 'parcel');
        expect(at.choices.isEmpty, isFalse);
        expect(typed(tester).trim(), 'parcel');
      });
    }

    testWidgets('From searches the words not yet submitted', (tester) async {
      final controller = await show(tester);
      await type(tester, 'parcel');
      await tapText(tester, 'From…');
      await tester.enterText(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.byType(TextField),
        ),
        'Parcel',
      );
      await tapText(tester, 'Show');
      final at = controller.location.value as SearchLocation;
      expect((at.text, at.choices.from), ('parcel', 'Parcel'));
      expect(typed(tester), 'parcel');
    });

    testWidgets('a tap elsewhere keeps the typed words', (tester) async {
      await show(tester);
      await type(tester, 'parcel');
      await tester.tapAt(const Offset(1200, 500));
      await tester.pump();
      expect(fieldFocused(tester), isFalse);
      expect(typed(tester), 'parcel');
    });

    testWidgets('the field follows searches made elsewhere', (tester) async {
      final controller = await show(tester);
      controller.search('parcel');
      await tester.pumpAndSettle();
      expect(typed(tester), 'parcel');
      await tapText(tester, 'Unread');
      expect((controller.location.value as SearchLocation).text, 'parcel');
      controller.goTo(const InboxLocation());
      await tester.pumpAndSettle();
      expect(typed(tester), '');
    });

    testWidgets('Tab goes through "Files" and on, not back', (tester) async {
      await show(tester);
      await tester.tap(find.byType(TextField));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(find.text('Files'), findsOneWidget);
      expect(fieldFocused(tester), isFalse);
      for (var i = 0; i < 3; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        expect(fieldFocused(tester), isFalse);
      }
      expect(find.text('Files'), findsNothing);
    });

    for (final textScale in [1.0, 1.5, 2.0]) {
      testWidgets('every filter in reach at any width, text $textScale', (
        tester,
      ) async {
        tester.platformDispatcher.textScaleFactorTestValue = textScale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final controller = await show(tester);
        controller.goTo(
          SearchLocation(
            '',
            choices: const SearchChoices()
                .withFrom('maximiliane.featherstonehaugh@northwind.example')
                .withPeriod(SearchPeriod.olderThanYear),
          ),
        );
        // Heights: a window and a short split screen, in turn.
        for (var width = 320.0; width <= 2560; width += 20) {
          tester.view.physicalSize = Size(width, width % 40 == 0 ? 900 : 420);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: 'width $width');
          final pane = tester.getRect(find.byType(MessageListPane));
          for (final label in [
            'From maximiliane.featherstonehaugh@northwind.example',
            'Unread',
            'Has attachment',
            'Older than a year',
          ]) {
            final chip = find.descendant(
              of: find.byType(SearchFilterBar),
              matching: find.text(label),
            );
            final rect = tester.getRect(chip);
            expect(
              rect.left >= pane.left && rect.right <= pane.right,
              isTrue,
              reason: '"$label" at width $width: $rect in $pane',
            );
            final text = tester.renderObject<RenderParagraph>(
              find.descendant(of: chip, matching: find.byType(RichText)),
            );
            expect(
              text.didExceedMaxLines,
              isFalse,
              reason: '"$label" cut at width $width',
            );
          }
        }
      });
    }
  });
}
