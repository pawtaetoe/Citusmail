// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:citusmail/src/core/theme/app_icons.dart';
import 'package:citusmail/src/core/theme/citusmail_theme.dart';
import 'package:citusmail/src/core/widgets/ui/ui.dart';
import 'package:citusmail/src/features/calendar/ui/month_grid.dart';
import 'package:citusmail/src/features/discover/state/tip_log.dart';
import 'package:citusmail/src/features/inbox/ui/list_section_header.dart';
import 'package:citusmail/src/features/inbox/ui/mail_shell.dart';
import 'package:citusmail/src/features/inbox/ui/message_tile.dart';
import 'package:citusmail/src/features/inbox/ui/sidebar.dart';
import 'package:citusmail/src/features/inbox/ui/sidebar_fold.dart';
import 'package:citusmail/src/features/settings/ui/settings_catalog.dart';
import 'package:citusmail/src/features/settings/ui/settings_page.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_fonts.dart';
import 'support/focus_ring.dart';
import 'support/many_accounts.dart';
import 'support/test_app.dart';

/// Keyboard focus is a solid 2px ring on every kind of control (WCAG
/// 2.4.7, and 3:1 by 1.4.11), for the keyboard only, moving nothing.
void main() {
  late TestApp app;
  setUpAll(loadAppFonts);
  setUp(() async {
    app = await TestApp.create();
    seedManyAccounts(app.store);
  });
  tearDown(() => app.dispose());

  double contrast(Color a, Color b) {
    final la = a.computeLuminance();
    final lb = b.computeLuminance();
    return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
  }

  final boundary = GlobalKey();

  Future<void> settle(WidgetTester tester) async {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> show(
    WidgetTester tester,
    Widget home, {
    required bool dark,
  }) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    TipLog(app.store).enabled = false;
    await tester.pumpWidget(
      RepaintBoundary(
        key: boundary,
        child: MaterialApp(
          theme: CitusmailTheme.light(platform: TargetPlatform.linux),
          darkTheme: CitusmailTheme.dark(platform: TargetPlatform.linux),
          themeMode: dark ? ThemeMode.dark : ThemeMode.light,
          // As the app does (app.dart).
          builder: (context, child) => CitusRowRing(child: child!),
          home: home,
        ),
      ),
    );
    await settle(tester);
  }

  Widget shell() => MailShell(
    notifications: false,
    services: app.services,
    onAddAccount: () {},
    onAccountsChanged: () {},
  );

  // The window's pixels, as RGBA.
  Future<ByteData> pixels(WidgetTester tester) async {
    final render =
        boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final data = await tester.runAsync(() async {
      final image = await render.toImage();
      final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      image.dispose();
      return bytes;
    });
    return data!;
  }

  // Pixels around [area] that turned into [color] since [before].
  int turned(ByteData before, ByteData after, Rect area, Color color) {
    final around = area.inflate(5);
    final want = [color.r, color.g, color.b].map((c) => (c * 255).round());
    var count = 0;
    for (var y = math.max(0, around.top.floor()); y < around.bottom; y++) {
      for (var x = math.max(0, around.left.floor()); x < around.right; x++) {
        final at = (y * 1440 + x) * 4;
        var i = 0;
        final matches = want.every(
          (c) => (after.getUint8(at + i++) - c).abs() <= 3,
        );
        if (matches && before.getUint32(at) != after.getUint32(at)) count++;
      }
    }
    return count;
  }

  FocusNode nodeOf(WidgetTester tester, Finder inside) {
    final widget = tester.widget(inside.first);
    return widget is EditableText
        ? widget.focusNode
        : Focus.of(tester.element(inside.first));
  }

  // Focuses as the keyboard does: a key, then the focus.
  Future<void> focus(WidgetTester tester, Finder inside) async {
    await tester.sendKeyEvent(LogicalKeyboardKey.f6);
    nodeOf(tester, inside).requestFocus();
    await settle(tester);
  }

  // [inside] is under the control's focus node; [area] is its box.
  Future<void> expectRing(
    WidgetTester tester,
    String what,
    Finder inside,
    Finder area,
    Color color,
  ) async {
    final rect = tester.getRect(area.first);
    final within = tester.getRect(inside.first);
    final before = await pixels(tester);
    await focus(tester, inside);
    expect(tester.getRect(area.first), rect, reason: '$what moved');
    expect(tester.getRect(inside.first), within, reason: '$what moved');
    // Most of a 2px line all the way round, so none of it is cut off.
    // Rounded corners blend, so a small button counts fewer.
    expect(
      turned(before, await pixels(tester), rect, color),
      greaterThan(2.25 * (rect.width + rect.height)),
      reason: what,
    );
  }

  Finder inSidebar(Finder finder) =>
      find.descendant(of: find.byType(Sidebar), matching: finder);
  Finder rowContent() => find.descendant(
    of: find.byType(MessageTile).at(1),
    matching: find.byType(Stack),
  );
  Finder boxOf(Finder inside, Type type) =>
      find.ancestor(of: inside, matching: find.byType(type)).first;

  for (final dark in [false, true]) {
    final name = dark ? 'dark' : 'light';
    final theme = dark
        ? CitusmailTheme.dark(platform: TargetPlatform.linux)
        : CitusmailTheme.light(platform: TargetPlatform.linux);
    final colors = theme.colorScheme;
    final primary = colors.primary;
    const onSidebar = CitusPalette.lagoonLight;

    test('$name: the ring is 3:1 against what it sits on', () {
      final tokens = theme.extension<CitusTokens>()!;
      final list = theme.extension<ListColors>()!;
      final sidebar = theme.extension<SidebarColors>()!;
      for (final (what, ring, background) in [
        ('surface', tokens.ring, colors.surface),
        ('card', tokens.ring, colors.surfaceContainerLowest),
        ('muted', tokens.ring, colors.surfaceContainer),
        ('list', tokens.ring, list.background),
        ('open row', tokens.ring, list.selected),
        ('popover', tokens.ring, tokens.popover),
        (
          'menu item',
          tokens.ring,
          Color.alphaBlend(tokens.hover, tokens.popover),
        ),
        ('sidebar', sidebar.ring, sidebar.background),
        (
          'sidebar row shown',
          sidebar.ring,
          Color.alphaBlend(sidebar.selected, sidebar.background),
        ),
        (
          'sidebar row under the pointer',
          sidebar.ring,
          Color.alphaBlend(sidebar.hover, sidebar.background),
        ),
        // Inside a filled button the ring is in the text's colour.
        ('filled button', colors.onPrimary, primary),
      ]) {
        final seen = Color.alphaBlend(ring, background);
        expect(
          contrast(seen, background),
          greaterThanOrEqualTo(3),
          reason: what,
        );
      }
    });

    testWidgets('$name: rows, sidebar and menu items', (tester) async {
      await show(tester, shell(), dark: dark);

      await expectRing(
        tester,
        'message row',
        rowContent(),
        find.byType(MessageTile).at(1),
        primary,
      );
      final inbox = inSidebar(find.text('Inbox'));
      await expectRing(
        tester,
        'sidebar row',
        inbox,
        boxOf(inbox, InkWell),
        onSidebar,
      );
      // The first account header's text, by its tooltip, after its arrow's.
      final header = inSidebar(find.byType(SidebarFoldHeader)).first;
      final account = find
          .descendant(of: header, matching: find.byType(Tooltip))
          .at(1);
      await expectRing(
        tester,
        'account row',
        account,
        boxOf(account, InkWell),
        onSidebar,
      );
      final arrow = find.descendant(
        of: header,
        matching: find.byIcon(AppIcons.expand),
      );
      await expectRing(
        tester,
        'account arrow',
        arrow,
        boxOf(arrow, IconButton),
        onSidebar,
      );
      final gear = inSidebar(find.byIcon(AppIcons.settings));
      await expectRing(
        tester,
        'sidebar button',
        gear,
        boxOf(gear, TextButton),
        onSidebar,
      );
      final dots = inSidebar(find.byIcon(AppIcons.moreHorizontal));
      await expectRing(
        tester,
        'account menu button',
        dots,
        boxOf(dots, IconButton),
        onSidebar,
      );

      await tester.tap(dots.first, kind: PointerDeviceKind.mouse);
      await settle(tester);
      final item = find.text('Remove account');
      await expectRing(
        tester,
        'menu item',
        item,
        boxOf(item, MenuItemButton),
        primary,
      );
    });

    testWidgets('$name: buttons, chips and fields', (tester) async {
      await show(
        tester,
        Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 24,
              children: [
                CitusButton(onPressed: () {}, child: const Text('Send')),
                IconButton(
                  onPressed: () {},
                  icon: const Icon(AppIcons.settings),
                ),
                TextButton(onPressed: () {}, child: const Text('Cancel')),
                FilledButton(onPressed: () {}, child: const Text('Confirm')),
                CitusChip(label: const Text('Unread'), onSelected: (_) {}),
                CitusChip(label: const Text('sam@x.example'), onDeleted: () {}),
                const SizedBox(width: 320, child: CitusInput(hint: 'Name')),
              ],
            ),
          ),
        ),
        dark: dark,
      );

      for (final (what, inside, area, color) in [
        ('button', find.text('Send'), find.byType(CitusButton), primary),
        (
          'icon button',
          find.byIcon(AppIcons.settings),
          find.byType(IconButton),
          primary,
        ),
        (
          'dialog text button',
          find.text('Cancel'),
          boxOf(find.text('Cancel'), TextButton),
          primary,
        ),
        (
          'dialog filled button',
          find.text('Confirm'),
          boxOf(find.text('Confirm'), FilledButton),
          colors.onPrimary,
        ),
        (
          'chip',
          find.text('Unread'),
          boxOf(find.text('Unread'), CitusChip),
          primary,
        ),
        (
          'chip remove',
          find.byIcon(AppIcons.close),
          boxOf(find.byIcon(AppIcons.close), InkResponse),
          primary,
        ),
        ('field', find.byType(EditableText), find.byType(TextField), primary),
      ]) {
        await expectRing(tester, what, inside, area, color);
      }
    });
  }

  for (final dark in [false, true]) {
    final name = dark ? 'dark' : 'light';
    final theme = dark
        ? CitusmailTheme.dark(platform: TargetPlatform.linux)
        : CitusmailTheme.light(platform: TargetPlatform.linux);
    final primary = theme.colorScheme.primary;

    testWidgets('$name: tile and card rows', (tester) async {
      await show(
        tester,
        Scaffold(
          body: ListView(
            padding: const EdgeInsets.all(24),
            children: [
              ListTile(title: const Text('Plain'), onTap: () {}),
              SwitchListTile(
                title: const Text('Switch'),
                value: true,
                onChanged: (_) {},
              ),
              CheckboxListTile(
                title: const Text('Check'),
                value: true,
                onChanged: (_) {},
              ),
              RadioGroup<int>(
                groupValue: 1,
                onChanged: (_) {},
                child: const RadioListTile(title: Text('Radio'), value: 1),
              ),
              CitusCard(onTap: () {}, child: const Text('Card')),
              ListTile(
                title: const Text('With a button'),
                onTap: () {},
                trailing: IconButton(
                  onPressed: () {},
                  icon: const Icon(AppIcons.settings),
                ),
              ),
            ],
          ),
        ),
        dark: dark,
      );

      for (final (what, type) in [
        ('Plain', ListTile),
        ('Switch', ListTile),
        ('Check', ListTile),
        ('Radio', ListTile),
        ('Card', Card),
      ]) {
        final text = find.text(what);
        await expectRing(tester, what, text, boxOf(text, type), primary);
      }

      // A button in a row has its own ring, and the row none.
      final row = boxOf(find.text('With a button'), ListTile);
      final before = await pixels(tester);
      await focus(tester, find.byIcon(AppIcons.settings));
      final rect = tester.getRect(row);
      expect(
        turned(before, await pixels(tester), rect, primary),
        lessThan(2 * (rect.width + rect.height)),
      );
    });

    testWidgets('$name: settings sections and section headers', (tester) async {
      await show(
        tester,
        SettingsPage(services: app.services, isAndroid: false),
        dark: dark,
      );
      for (final what in [
        'settings-search',
        'settings-rail-${SettingsCatalog.sections.first.id}',
        'settings-rail-${SettingsCatalog.sections.last.id}',
      ]) {
        final row = find.byKey(ValueKey(what));
        final inside = find.descendant(of: row, matching: find.byType(Icon));
        await expectRing(tester, what, inside, row, primary);
      }

      await show(tester, shell(), dark: dark);
      final header = find.byType(SectionHeader).first;
      final icon = find.descendant(of: header, matching: find.byType(Icon));
      await expectRing(
        tester,
        'section header',
        icon,
        boxOf(icon, InkWell),
        primary,
      );
    });

    testWidgets('$name: calendar days, the picked one too', (tester) async {
      final today = DateTime(2026, 11, 10);
      await show(
        tester,
        Scaffold(
          body: SizedBox(
            width: 420,
            height: 100,
            child: Row(
              children: [
                for (final picked in [false, true])
                  Expanded(
                    child: DayCell(
                      key: ValueKey(picked),
                      day: today.add(Duration(days: picked ? 1 : 0)),
                      today: DateTime(2026, 11),
                      busy: false,
                      picked: picked,
                      focusNode: FocusNode(),
                      now: today,
                      onTap: (_) {},
                      onOpen: (_) {},
                    ),
                  ),
              ],
            ),
          ),
        ),
        dark: dark,
      );
      for (final (picked, color) in [
        (false, primary),
        (true, theme.colorScheme.onPrimary),
      ]) {
        final number = find.descendant(
          of: find.byKey(ValueKey(picked)),
          matching: find.byType(FittedBox),
        );
        final box = boxOf(number, InkWell);
        final before = await pixels(tester);
        await focus(tester, number);
        final rect = tester.getRect(box);
        expect(
          turned(before, await pixels(tester), rect, color),
          greaterThan(2 * (rect.width + rect.height)),
          reason: 'picked: $picked',
        );
      }
    });
  }

  testWidgets('a row ring goes with its row, and not past its list', (
    tester,
  ) async {
    final primary = CitusmailTheme.light().colorScheme.primary;
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await show(
      tester,
      Scaffold(
        body: Padding(
          padding: const EdgeInsets.only(top: 200),
          child: ListView(
            controller: scroll,
            children: [
              for (var i = 0; i < 40; i++)
                ListTile(title: Text('Row $i'), onTap: () {}),
            ],
          ),
        ),
      ),
      dark: false,
    );
    final before = await pixels(tester);
    await focus(tester, find.text('Row 2'));
    final row = boxOf(find.text('Row 2'), ListTile);
    scroll.jumpTo(60);
    await settle(tester);
    final rect = tester.getRect(row);
    expect(
      turned(before, await pixels(tester), rect, primary),
      greaterThan(2.5 * (rect.width + rect.height)),
      reason: 'follows the row',
    );
    // Half above the list's top: nothing of the ring is drawn over there.
    scroll.jumpTo(tester.getRect(row).top - 200 + 60 + 20);
    await settle(tester);
    final data = await pixels(tester);
    final above = Rect.fromLTRB(0, 100, 1440, 194);
    expect(turned(before, data, above, primary), 0);
  });

  testWidgets('the list\'s sync status shows keyboard focus', (tester) async {
    await show(tester, shell(), dark: false);
    await expectKeyboardRing(
      tester,
      find
          .descendant(
            of: find.byTooltip('Check for new mail'),
            matching: find.byType(Row),
          )
          .first,
    );
  });

  testWidgets('a mouse or a tap leaves no ring, the next key does', (
    tester,
  ) async {
    final primary = CitusmailTheme.light().colorScheme.primary;
    await show(tester, shell(), dark: false);
    final area = find.byType(MessageTile).at(1);
    final rect = tester.getRect(area);

    for (final kind in [PointerDeviceKind.mouse, PointerDeviceKind.touch]) {
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.tapAt(const Offset(1, 1), kind: kind);
      await settle(tester);
      final before = await pixels(tester);
      // Focus that arrives without a key, as after a click opens a menu.
      nodeOf(tester, rowContent()).requestFocus();
      await settle(tester);
      // A few blended pixels in the wash may land on it; a ring is over 1000.
      expect(turned(before, await pixels(tester), rect, primary), lessThan(20));

      // Shift may be the start of a click or of #.
      await tester.sendKeyEvent(LogicalKeyboardKey.shiftLeft);
      await settle(tester);
      expect(turned(before, await pixels(tester), rect, primary), lessThan(20));

      await tester.sendKeyEvent(LogicalKeyboardKey.f6);
      await settle(tester);
      expect(
        turned(before, await pixels(tester), rect, primary),
        greaterThan(2.5 * (rect.width + rect.height)),
      );
    }
  });
}
