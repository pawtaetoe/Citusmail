// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:math' as math;

import 'package:citusmail/src/core/theme/citusmail_theme.dart';
import 'package:citusmail/src/features/settings/ui/settings_catalog.dart';
import 'package:citusmail/src/features/settings/ui/settings_nav.dart';
import 'package:citusmail/src/features/settings/ui/settings_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_fonts.dart';
import 'support/test_app.dart';

/// Settings at any width and text size, and its switches' contrast.
void main() {
  late TestApp app;
  setUpAll(loadAppFonts);
  setUp(() async => app = await TestApp.create());
  tearDown(() => app.dispose());

  Future<void> show(
    WidgetTester tester, {
    required double width,
    required double scale,
    double height = 900,
  }) async {
    tester.view.physicalSize = Size(width, height);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        key: UniqueKey(),
        theme: CitusmailTheme.light(platform: TargetPlatform.linux),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: SettingsPage(services: app.services, isAndroid: false),
      ),
    );
    await tester.pump();
  }

  // The text shows whole, with no word broken over two lines.
  void expectWhole(WidgetTester tester, Finder text, String reason) {
    final paragraph = tester.renderObject<RenderParagraph>(
      find.descendant(of: text, matching: find.byType(RichText)),
    );
    expect(paragraph.didExceedMaxLines, isFalse, reason: reason);
    expect(
      paragraph.getMinIntrinsicWidth(double.infinity),
      lessThanOrEqualTo(paragraph.size.width + 0.5),
      reason: reason,
    );
  }

  testWidgets('section names are whole at every width and text size', (
    tester,
  ) async {
    for (final scale in [1.0, 1.3, 2.0]) {
      for (var width = 320.0; width <= 2560; width += 80) {
        await show(tester, width: width, scale: scale);
        final at = 'width $width, text $scale';
        expect(tester.takeException(), isNull, reason: at);
        if (width < SettingsPage.twoPaneWidth) continue;
        final rail = find.byType(SettingsRail);
        for (final section in SettingsCatalog.sections) {
          final name = find.descendant(
            of: rail,
            matching: find.text(section.shortTitle),
          );
          expectWhole(tester, name, '$at: ${section.shortTitle}');
        }
        expectWhole(
          tester,
          find.descendant(of: rail, matching: find.text('Search settings')),
          at,
        );
      }
    }
  });

  testWidgets('a short window with large text still reaches every section', (
    tester,
  ) async {
    for (final height in [360.0, 500.0, 700.0]) {
      await show(tester, width: 720, height: height, scale: 2);
      expect(tester.takeException(), isNull, reason: 'height $height');
      final last = find.byKey(
        ValueKey('settings-rail-${SettingsCatalog.sections.last.id}'),
      );
      if (last.evaluate().isEmpty) {
        await tester.scrollUntilVisible(
          last,
          100,
          scrollable: find.descendant(
            of: find.byType(SettingsRail),
            matching: find.byType(Scrollable),
          ),
        );
      }
      await tester.ensureVisible(last);
      await tester.pump();
      expect(tester.getRect(last).bottom, lessThanOrEqualTo(height));
    }
  });

  testWidgets('a row beside the sections is clear of the line, evenly', (
    tester,
  ) async {
    for (final scale in [1.0, 2.0]) {
      for (var width = 720.0; width <= 2560; width += 230) {
        await show(tester, width: width, scale: scale);
        final row = find.ancestor(
          of: find.text('Licences'),
          matching: find.byType(ListTile),
        );
        final box = tester.getRect(row);
        final line = tester.getRect(find.byType(VerticalDivider));
        final at = 'width $width, text $scale';
        expect(
          box.left - line.center.dx,
          greaterThanOrEqualTo(CitusSpace.s),
          reason: at,
        );
        final icon = tester.getRect(
          find.descendant(of: row, matching: find.byType(Icon)).first,
        );
        final end = tester.getRect(
          find.descendant(of: row, matching: find.byType(Icon)).last,
        );
        expect(icon.left - box.left, box.right - end.right, reason: at);
      }
    }
  });

  testWidgets('the mail from services switch says what it covers', (
    tester,
  ) async {
    await show(tester, width: 1200, scale: 1);
    expect(find.text('Also for mail from services'), findsOneWidget);
    expect(
      SettingsCatalog.search('Also for mail from services', android: false),
      isNotEmpty,
    );
  });

  // 3:1 for a control and its state (WCAG 1.4.11).
  double contrast(Color a, Color b) {
    final la = a.computeLuminance();
    final lb = b.computeLuminance();
    return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
  }

  for (final (name, theme) in [
    ('light', CitusmailTheme.light()),
    ('dark', CitusmailTheme.dark()),
  ]) {
    test('$name: a switch that is off can be seen', () {
      final colors = theme.colorScheme;
      const off = <WidgetState>{};
      final look = theme.switchTheme;
      final outline = look.trackOutlineColor!.resolve(off)!;
      final thumb = look.thumbColor!.resolve(off)!;
      final track = look.trackColor!.resolve(off)!;
      for (final background in [
        colors.surface,
        colors.surfaceContainerLowest,
        colors.primaryContainer,
      ]) {
        expect(
          contrast(Color.alphaBlend(outline, background), background),
          greaterThanOrEqualTo(3),
          reason: 'outline on $background',
        );
      }
      expect(contrast(thumb, track), greaterThanOrEqualTo(2.9));
      const disabled = {WidgetState.disabled};
      expect(look.thumbColor!.resolve(disabled), isNot(thumb));
    });
  }
}
