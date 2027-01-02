// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:citusmail/src/core/theme/app_icons.dart';
import 'package:citusmail/src/core/theme/citusmail_theme.dart';
import 'package:citusmail/src/core/widgets/ui/ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// The shared components (core/widgets/ui): one look per kind of
/// control, and the keyboard working on each.
void main() {
  Future<void> pump(
    WidgetTester tester,
    Widget child, {
    bool dark = false,
    TargetPlatform platform = TargetPlatform.android,
  }) => tester.pumpWidget(
    MaterialApp(
      theme: CitusmailTheme.light(platform: platform),
      darkTheme: CitusmailTheme.dark(platform: platform),
      themeMode: dark ? ThemeMode.dark : ThemeMode.light,
      home: Scaffold(
        body: Padding(padding: const EdgeInsets.all(24), child: child),
      ),
    ),
  );

  group('tokens', () {
    test('mouse density on desktops, touch elsewhere', () {
      expect(
        CitusDensity.forPlatform(TargetPlatform.linux),
        CitusDensity.mouse,
      );
      expect(
        CitusDensity.forPlatform(TargetPlatform.windows),
        CitusDensity.mouse,
      );
      expect(
        CitusDensity.forPlatform(TargetPlatform.android),
        CitusDensity.touch,
      );
      expect(CitusDensity.forPlatform(TargetPlatform.iOS), CitusDensity.touch);
    });

    test('the theme carries the tokens, with its density', () {
      final desktop = CitusmailTheme.light(platform: TargetPlatform.linux);
      final phone = CitusmailTheme.dark(platform: TargetPlatform.android);
      expect(desktop.extension<CitusTokens>()!.height(), 36);
      expect(phone.extension<CitusTokens>()!.height(), 44);
      expect(phone.extension<CitusTokens>()!.ring, phone.colorScheme.primary);
    });

    test('popover corners run parallel to their items', () {
      expect(
        CitusTokens.radiusPopover,
        CitusTokens.radiusItem + CitusTokens.popoverPadding,
      );
    });
  });

  group('CitusSelect', () {
    Widget select(ValueChanged<String> onChanged, {String value = 'b'}) =>
        Align(
          alignment: Alignment.topLeft,
          child: CitusSelect<String>(
            value: value,
            label: 'Letter',
            options: const [
              CitusSelectOption('a', 'Alpha'),
              CitusSelectOption('b', 'Bravo'),
              CitusSelectOption('c', 'Charlie'),
            ],
            onChanged: onChanged,
          ),
        );

    testWidgets('opens, picks and closes with a tap', (tester) async {
      String? picked;
      await pump(tester, select((v) => picked = v));
      expect(find.text('Bravo'), findsOneWidget);
      expect(find.text('Alpha'), findsNothing);

      await tester.tap(find.text('Bravo'));
      await tester.pumpAndSettle();
      expect(find.text('Alpha'), findsOneWidget);
      expect(find.text('Bravo'), findsNWidgets(2), reason: 'trigger and item');

      await tester.tap(find.text('Charlie'));
      await tester.pumpAndSettle();
      expect(picked, 'c');
      expect(find.text('Alpha'), findsNothing, reason: 'closed');
    });

    testWidgets('opens, picks and closes with the keyboard', (tester) async {
      String? picked;
      await pump(tester, select((v) => picked = v));

      // Tab to the trigger; Enter opens it with the current option
      // focused.
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('Alpha'), findsOneWidget);

      // Down to Charlie, Enter picks it and closes.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(picked, 'c');
      expect(find.text('Alpha'), findsNothing);

      // Down opens it too; Escape closes without picking.
      picked = null;
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(find.text('Alpha'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Alpha'), findsNothing);
      expect(picked, isNull);
    });

    testWidgets('the current option is checked', (tester) async {
      await pump(tester, select((_) {}));
      await tester.tap(find.text('Bravo'));
      await tester.pumpAndSettle();
      final bravo = find.ancestor(
        of: find.text('Bravo').last,
        matching: find.byType(CitusMenuItem),
      );
      expect(tester.widget<CitusMenuItem>(bravo).checked, isTrue);
      expect(
        find.descendant(of: bravo, matching: find.byIcon(AppIcons.done)),
        findsOneWidget,
      );
    });

    testWidgets('disabled without onChanged', (tester) async {
      await pump(
        tester,
        const CitusSelect<String>(
          value: 'a',
          options: [CitusSelectOption('a', 'Alpha')],
          onChanged: null,
        ),
      );
      await tester.tap(find.text('Alpha'));
      await tester.pumpAndSettle();
      expect(find.byType(CitusMenuItem), findsNothing);
    });

    testWidgets('as tall as a button of its density', (tester) async {
      for (final (platform, height) in [
        (TargetPlatform.linux, 36.0),
        (TargetPlatform.android, 48.0),
      ]) {
        await pump(
          tester,
          Row(
            mainAxisAlignment: MainAxisAlignment.start,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CitusSelect<String>(
                value: 'a',
                options: const [CitusSelectOption('a', 'Alpha')],
                onChanged: (_) {},
              ),
              CitusButton(onPressed: () {}, child: const Text('Go')),
            ],
          ),
          platform: platform,
        );
        // The app's theme animates between the two.
        await tester.pumpAndSettle();
        // (On touch both take taps over 48dp.)
        expect(tester.getSize(find.byType(CitusSelectTrigger)).height, height);
        expect(tester.getSize(find.byType(FilledButton)).height, height);
      }
    });
  });

  group('CitusButton', () {
    testWidgets('every variant renders and takes a tap', (tester) async {
      final tapped = <CitusButtonVariant>[];
      await pump(
        tester,
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final v in CitusButtonVariant.values)
              CitusButton(
                variant: v,
                onPressed: () => tapped.add(v),
                child: Text(v.name),
              ),
          ],
        ),
      );
      for (final v in CitusButtonVariant.values) {
        await tester.tap(find.text(v.name));
      }
      expect(tapped, CitusButtonVariant.values);
    });

    testWidgets('the main and destructive ones are filled', (tester) async {
      final theme = CitusmailTheme.light();
      await pump(
        tester,
        Column(
          children: [
            CitusButton(onPressed: () {}, child: const Text('Save')),
            CitusButton(
              variant: CitusButtonVariant.destructive,
              onPressed: () {},
              child: const Text('Delete'),
            ),
          ],
        ),
      );
      Color? fill(String label) => tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, label))
          .style
          ?.backgroundColor
          ?.resolve({});
      expect(fill('Save'), theme.colorScheme.primary);
      expect(fill('Delete'), theme.colorScheme.error);
    });

    testWidgets('sizes: small, medium, large and icon', (tester) async {
      await pump(
        platform: TargetPlatform.linux,
        tester,
        Wrap(
          children: [
            for (final s in CitusSize.values)
              CitusButton(
                key: ValueKey(s.name),
                size: s,
                onPressed: () {},
                child: Text(s.name),
              ),
            CitusButton.icon(
              key: const ValueKey('icon'),
              icon: Icons.add,
              tooltip: 'Add',
              onPressed: () {},
            ),
          ],
        ),
      );
      double height(CitusSize size) =>
          tester.getSize(find.byKey(ValueKey(size.name))).height;
      expect(height(CitusSize.sm), 32);
      expect(height(CitusSize.md), 36);
      expect(height(CitusSize.lg), 40);
      expect(
        tester.getSize(find.byKey(const ValueKey('icon'))),
        const Size(36, 36),
      );
      expect(find.byTooltip('Add'), findsOneWidget);
    });

    testWidgets('loading shows a spinner and ignores taps', (tester) async {
      var taps = 0;
      await pump(
        tester,
        CitusButton(
          loading: true,
          onPressed: () => taps++,
          child: const Text('Saving'),
        ),
      );
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      await tester.tap(find.text('Saving'));
      expect(taps, 0);
    });

    testWidgets('the focus ring shows for the keyboard only', (tester) async {
      await pump(
        tester,
        Column(
          children: [CitusButton(onPressed: () {}, child: const Text('One'))],
        ),
      );
      CustomPaint ring() => tester.widget<CustomPaint>(
        find
            .descendant(
              of: find.byType(CitusFocusRing),
              matching: find.byType(CustomPaint),
            )
            .first,
      );
      expect(ring().foregroundPainter, isNull);

      // Tab to it: a ring.
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(ring().foregroundPainter, isNotNull);

      // A tap (touch or mouse) hides it, though it keeps the focus.
      await tester.tap(find.text('One'));
      await tester.pump();
      expect(ring().foregroundPainter, isNull);
    });
  });

  group('CitusMenu', () {
    testWidgets('a "more" menu: items, separators, a check', (tester) async {
      var archived = 0;
      await pump(
        tester,
        Align(
          alignment: Alignment.topLeft,
          child: CitusMenuButton(
            items: [
              CitusMenuItem(
                icon: Icons.archive_outlined,
                onSelected: () => archived++,
                child: const Text('Archive'),
              ),
              const CitusMenuSeparator(),
              CitusMenuItem(
                checked: true,
                onSelected: () {},
                child: const Text('Pinned'),
              ),
            ],
          ),
        ),
      );
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      expect(find.byType(CitusMenuSeparator), findsOneWidget);
      expect(find.byIcon(AppIcons.done), findsOneWidget);
      await tester.tap(find.text('Archive'));
      await tester.pumpAndSettle();
      expect(archived, 1);
      expect(find.text('Archive'), findsNothing);
    });

    Widget menuAt(Alignment alignment) => Align(
      alignment: alignment,
      child: CitusMenuButton(
        items: [
          for (final label in ['One', 'Two', 'Three'])
            CitusMenuItem(onSelected: () {}, child: Text(label)),
        ],
      ),
    );

    for (final key in [
      LogicalKeyboardKey.enter,
      LogicalKeyboardKey.numpadEnter,
      LogicalKeyboardKey.space,
    ]) {
      testWidgets('holding ${key.debugName} picks once', (tester) async {
        var picked = 0;
        await pump(
          tester,
          Align(
            alignment: Alignment.topLeft,
            child: CitusMenuButton(
              items: [
                CitusMenuItem(
                  autofocus: true,
                  onSelected: () => picked++,
                  child: const Text('Archive'),
                ),
                CitusMenuItem(
                  closeOnSelect: false,
                  onSelected: () => picked++,
                  child: const Text('Count'),
                ),
              ],
            ),
          ),
        );
        Future<void> hold() async {
          await tester.sendKeyDownEvent(key);
          await tester.pumpAndSettle();
          for (var i = 0; i < 10; i++) {
            await tester.sendKeyRepeatEvent(key);
            await tester.pumpAndSettle();
          }
          await tester.sendKeyUpEvent(key);
          await tester.pumpAndSettle();
        }

        // On the button, a held key opens the menu and picks nothing.
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await hold();
        expect(find.text('Archive'), findsOneWidget);
        expect(picked, 0);

        // The menu closes and stays closed.
        await hold();
        expect(picked, 1);
        expect(find.text('Archive'), findsNothing);

        // The next press works, also in a menu that stays open.
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await hold();
        expect(picked, 2);
        await hold();
        expect(picked, 3);
        expect(find.text('Count'), findsOneWidget);
      });
    }

    testWidgets('keeps its items until the exit ends', (tester) async {
      await pump(tester, menuAt(Alignment.topLeft));
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('One'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(find.text('One'), findsNothing);
    });

    testWidgets('opens below the trigger with room there', (tester) async {
      await pump(tester, menuAt(Alignment.topLeft));
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.byType(CitusPopover)).dy,
        greaterThan(tester.getBottomLeft(find.byTooltip('More')).dy),
      );
    });

    testWidgets('flips above the trigger near the bottom', (tester) async {
      await pump(tester, menuAt(Alignment.bottomLeft));
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      expect(
        tester.getBottomLeft(find.byType(CitusPopover)).dy,
        lessThan(tester.getTopLeft(find.byTooltip('More')).dy),
      );
    });
  });

  group('CitusChip', () {
    testWidgets('removable, with a named ×', (tester) async {
      var removed = false;
      await pump(
        tester,
        CitusChip(
          label: const Text('Priya Shah'),
          tooltip: 'priya@studio.example',
          onDeleted: () => removed = true,
          deleteTooltip: 'Remove Priya Shah',
        ),
      );
      await tester.tap(find.byTooltip('Remove Priya Shah'));
      expect(removed, isTrue);
    });

    testWidgets('a filter switches on and off', (tester) async {
      final values = <bool>[];
      await pump(
        tester,
        CitusChip(
          label: const Text('Quiet'),
          selected: false,
          onSelected: values.add,
        ),
      );
      await tester.tap(find.text('Quiet'));
      expect(values, [true]);
    });
  });

  group('CitusSegmented', () {
    testWidgets('picks a segment', (tester) async {
      var value = 'recent';
      await pump(
        tester,
        StatefulBuilder(
          builder: (context, setState) => CitusSegmented<String>(
            segments: const [
              CitusSegment('recent', 'Recent'),
              CitusSegment('name', 'A–Z'),
            ],
            selected: value,
            onChanged: (v) => setState(() => value = v),
          ),
        ),
      );
      await tester.tap(find.text('A–Z'));
      await tester.pumpAndSettle();
      expect(value, 'name');
    });
  });

  group('dark mode', () {
    testWidgets('popovers and fields take the dark surfaces', (tester) async {
      final dark = CitusmailTheme.dark();
      await pump(
        tester,
        Align(
          alignment: Alignment.topLeft,
          child: CitusSelect<String>(
            value: 'a',
            options: const [CitusSelectOption('a', 'Alpha')],
            onChanged: (_) {},
          ),
        ),
        dark: true,
      );
      final tokens = dark.extension<CitusTokens>()!;
      expect(tokens.popover, dark.colorScheme.surfaceContainer);
      await tester.tap(find.text('Alpha'));
      await tester.pumpAndSettle();
      final surface = tester.widget<Material>(
        find
            .descendant(
              of: find.byType(CitusPopover),
              matching: find.byType(Material),
            )
            .first,
      );
      expect(surface.color, tokens.popover);
      expect(
        (surface.shape! as RoundedRectangleBorder).side,
        BorderSide(color: dark.colorScheme.outlineVariant),
      );
    });

    testWidgets('a dialog asks and answers', (tester) async {
      late BuildContext context;
      await pump(
        tester,
        Builder(
          builder: (c) {
            context = c;
            return const SizedBox();
          },
        ),
        dark: true,
      );
      final answer = confirmDialog(
        context,
        title: 'Delete it?',
        message: 'It can\'t be recovered.',
        confirm: 'Delete',
        destructive: true,
      );
      await tester.pumpAndSettle();
      expect(find.byType(CitusDialog), findsOneWidget);
      expect(find.text('It can\'t be recovered.'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();
      expect(await answer, isTrue);
    });
  });
}
