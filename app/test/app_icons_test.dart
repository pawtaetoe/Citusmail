// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:io';

import 'package:citusmail/src/core/text/mail_text.dart';
import 'package:citusmail/src/core/theme/app_icons.dart';
import 'package:citusmail/src/core/theme/citusmail_theme.dart';
import 'package:citusmail/src/features/inbox/ui/mail_shell.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_store/mail_store.dart';

import 'support/settle.dart';
import 'support/test_app.dart';

/// Phosphor Regular everywhere; Fill only for what is on.
void main() {
  test('the vocabulary is Phosphor Regular, with Fill "on" states', () {
    for (final icon in [
      AppIcons.inbox,
      AppIcons.snooze,
      AppIcons.unsnooze,
      AppIcons.block,
      AppIcons.original,
      AppIcons.pinOff,
      AppIcons.flight,
      AppIcons.showPassword,
      AppIcons.answerYes,
    ]) {
      expect(icon.fontFamily, 'Phosphor');
    }
    for (final (off, on) in [
      (AppIcons.inbox, AppIcons.inboxOn),
      (AppIcons.pinOff, AppIcons.pinOn),
      (AppIcons.receipt, AppIcons.receiptOn),
      (AppIcons.answerYes, AppIcons.answeredYes),
    ]) {
      expect(on.fontFamily, 'PhosphorFill');
      expect(on.codePoint, off.codePoint);
    }
  });

  test('pages take their icons from AppIcons, not Icons directly', () {
    // Every glyph goes through AppIcons, so one concept keeps one icon
    // and one icon style holds. Add a name there rather than an
    // exception here.
    final direct = RegExp(r'(?<![A-Za-z_])Icons\.[a-z_0-9]+');
    final found = <String>[];
    for (final file in Directory('lib').listSync(recursive: true)) {
      if (file is! File || !file.path.endsWith('.dart')) continue;
      if (file.path.endsWith('app_icons.dart')) continue;
      final lines = file.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        for (final m in direct.allMatches(lines[i])) {
          found.add('${file.path}:${i + 1} ${m[0]}');
        }
      }
    }
    expect(found, isEmpty);
  });

  test('a page means the same thing with the same icon', () {
    expect(AppIcons.screener, AppIcons.unblock);
    expect(AppIcons.pins, AppIcons.pinOff);
    expect(AppIcons.appointments, AppIcons.addToCalendar);
  });

  test('a Smart Inbox section uses the same icon as its place', () {
    expect(MailText.sectionIcon(SmartSection.pinned), AppIcons.pins);
    expect(MailText.sectionIcon(SmartSection.snoozed), AppIcons.snoozed);
    expect(MailText.sectionIcon(SmartSection.screener), AppIcons.screener);
  });

  late TestApp app;
  setUp(() async => app = await TestApp.create());
  tearDown(() => app.dispose());

  testWidgets('the sidebar and reader use it', (tester) async {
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
    expect(find.byIcon(Icons.inbox), findsNothing);
    expect(find.byIcon(AppIcons.inbox), findsWidgets);

    await tester.tap(find.text('Hello there'));
    await settleMail(tester);
    expect(find.byIcon(Icons.code), findsNothing);
    expect(find.byIcon(Icons.block), findsNothing);
    expect(find.byIcon(Icons.snooze), findsNothing);
    expect(find.byIcon(AppIcons.block), findsOneWidget);
    // Seldom-needed actions are under More.
    await tester.tap(find.byTooltip('More'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byIcon(AppIcons.original), findsOneWidget);
  });
}
