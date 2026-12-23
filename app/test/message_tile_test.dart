// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:citusmail/src/core/theme/citusmail_theme.dart';
import 'package:citusmail/src/features/inbox/ui/mail_shell.dart';
import 'package:citusmail/src/features/inbox/ui/message_tile.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';

import 'support/test_app.dart';

void main() {
  late TestApp app;

  setUp(() async => app = await TestApp.create());
  tearDown(() => app.dispose());

  /// The inbox on a phone (rows swipe there).
  Future<void> show(WidgetTester tester) async {
    tester.view.physicalSize = const Size(400, 800);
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
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 400)),
    );
    await tester.pump(const Duration(milliseconds: 200));
  }

  /// The row whose screen reader label names [sender].
  SemanticsNode rowOf(WidgetTester tester, String sender) =>
      tester.getSemantics(find.bySemanticsLabel(RegExp('From $sender\\.')));

  Set<String> actionsOf(SemanticsNode node) => {
    for (final id
        in node.getSemanticsData().customSemanticsActionIds ?? <int>[])
      CustomSemanticsAction.getAction(id)!.label!,
  };

  testWidgets('large text: the sender line grows instead of clipping', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await show(tester);

    expect(tester.takeException(), isNull);
    // 14 px semibold at line height 1.43, doubled: about 40 px.
    expect(tester.getSize(find.text('Carol')).height, greaterThan(39));
    final tile = find.ancestor(
      of: find.text('Lunch?'),
      matching: find.byType(MessageTile),
    );
    expect(
      tester.getRect(find.text('Lunch?')).bottom,
      lessThanOrEqualTo(tester.getRect(tile).bottom),
    );
  });

  testWidgets('large text: the code line grows instead of clipping', (
    tester,
  ) async {
    final inbox = app.store.mailboxes.inbox(
      app.store.accounts.all().single.id,
    )!;
    app.store.messages.upsertSummaries(inbox.id, [
      MessageSummary(
        uid: 20,
        receivedAt: DateTime.utc(2026, 10, 20, 8),
        subject: 'Your verification code',
        from: const MailAddress(localPart: 'no-reply', domain: 'bank.example'),
        category: MessageCategory.codes,
        code: '482913',
      ),
    ]);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await show(tester);
    // Below the tidy-up offer, off a phone screen at this size.
    await tester.ensureVisible(find.text('482913', skipOffstage: false));
    await tester.pump();

    expect(tester.takeException(), isNull);
    // The 12.5 px preview at line height 1.35, doubled: about 34 px.
    final code = find.text('482913');
    expect(tester.getSize(code).height, greaterThan(33));
    final copy = find.byKey(const ValueKey('copy-code-482913'));
    expect(
      tester.getRect(code).bottom,
      lessThanOrEqualTo(tester.getRect(copy).bottom),
    );
    final tile = find.ancestor(of: code, matching: find.byType(MessageTile));
    expect(
      tester.getRect(copy).bottom,
      lessThanOrEqualTo(tester.getRect(tile).bottom),
    );
  });

  group('screen readers', () {
    testWidgets('each row offers the swipe actions', (tester) async {
      final semantics = tester.ensureSemantics();
      await show(tester);

      // No Trash folder in this account: deleting would be forever, so
      // Move to Trash isn't offered.
      expect(actionsOf(rowOf(tester, 'Carol')), {
        'Peek',
        'Archive',
        'Mark as read',
      });
      expect(actionsOf(rowOf(tester, 'Dave')), {
        'Peek',
        'Archive',
        'Mark as unread',
      });
      semantics.dispose();
    });

    testWidgets('the Archive action archives', (tester) async {
      final semantics = tester.ensureSemantics();
      await show(tester);

      final row = rowOf(tester, 'Carol');
      row.owner!.performAction(
        row.id,
        SemanticsAction.customAction,
        CustomSemanticsAction.getIdentifier(
          const CustomSemanticsAction(label: 'Archive'),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.text('Archived'), findsOneWidget);
      expect(find.text('Lunch?'), findsNothing);
      semantics.dispose();
    });
  });

  testWidgets('a swipe to delete forever stays and says how', (tester) async {
    await show(tester);

    await tester.drag(find.text('Lunch?'), const Offset(-350, 0));
    await tester.pumpAndSettle();

    expect(find.text('Lunch?'), findsOneWidget);
    expect(
      find.text('To delete it forever, open it and choose Delete forever.'),
      findsOneWidget,
    );
  });
}
