// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:citusmail/src/core/theme/citusmail_theme.dart';
import 'package:citusmail/src/features/inbox/ui/mail_shell.dart';
import 'package:citusmail/src/features/inbox/ui/message_tile.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';

import 'support/test_app.dart';

void main() {
  late TestApp app;

  setUp(() async => app = await TestApp.create());
  tearDown(() => app.dispose());

  /// The inbox on a phone (rows swipe there).
  Future<void> show(WidgetTester tester, {TargetPlatform? platform}) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: CitusmailTheme.light().copyWith(platform: platform),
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

  testWidgets('hovering a row moves no text, at any width or text size', (
    tester,
  ) async {
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    const longName =
        'Éléonore Ångström-Ñúñez of the Very Long Committee for Ünusual '
        'Affairs and Other Matters';
    const longSubject =
        'ÉÅÑÔ: minutes of the annual meeting, with every appendix and the '
        'corrections to last year';
    final inbox = app.store.mailboxes.inbox(
      app.store.accounts.all().single.id,
    )!;
    app.store.messages.upsertSummaries(inbox.id, [
      MessageSummary(
        uid: 20,
        receivedAt: DateTime.utc(2026, 10, 20, 8),
        subject: longSubject,
        from: const MailAddress(
          displayName: longName,
          localPart: 'eleonore',
          domain: 'club.example',
        ),
      ),
    ]);
    await show(tester, platform: TargetPlatform.linux);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);

    final sender = find.text(longName);
    final subject = find.text(longSubject);
    final tile = find.ancestor(of: subject, matching: find.byType(MessageTile));
    // The sender may narrow on hover, so only its corner and height.
    List<Object> rects() => [
      tester.getRect(tile),
      tester.getTopLeft(sender),
      tester.getSize(sender).height,
      tester.getRect(subject),
    ];
    // Whether an opaque box in the row lies over the subject.
    bool covered() => find
        .descendant(of: tile, matching: find.byType(DecoratedBox))
        .evaluate()
        .any((element) {
          final decoration = (element.widget as DecoratedBox).decoration;
          final box = element.renderObject! as RenderBox;
          return decoration is BoxDecoration &&
              decoration.color?.a == 1 &&
              (box.localToGlobal(Offset.zero) & box.size).overlaps(
                tester.getRect(subject),
              );
        });

    for (final scale in [1.0, 1.25, 1.5, 1.75, 2.0]) {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      for (var width = 320.0; width <= 2560; width += 160) {
        final at = 'width $width, text $scale';
        // Tall enough to hold the row below others, stacked too.
        tester.view.physicalSize = Size(width, 3000);
        await mouse.moveTo(Offset.zero);
        await tester.pumpAndSettle();
        final rest = rects();

        final row = rest.first as Rect;
        await mouse.moveTo(row.bottomLeft + const Offset(20, -8));
        await tester.pumpAndSettle();
        // The unseen copy of the buttons can't be hit.
        final archive = find
            .descendant(of: tile, matching: find.byTooltip('Archive (E)'))
            .hitTestable();

        expect(tester.takeException(), isNull, reason: at);
        expect(rects(), rest, reason: at);
        expect(archive, findsOneWidget, reason: at);
        // Beside the buttons, or under them in a stacked row.
        final name = tester.getRect(sender);
        final button = tester.getRect(archive);
        expect(
          name.right <= button.left || name.top >= button.bottom,
          isTrue,
          reason: at,
        );
        expect(covered(), isFalse, reason: at);
        expect(
          tester.getRect(archive).bottom,
          // At most the subject line's leading.
          lessThanOrEqualTo((rest.last as Rect).top + 4 * scale),
          reason: at,
        );
      }
    }
  });

  testWidgets('hover buttons are reached once by Tab and screen readers', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await show(tester, platform: TargetPlatform.linux);
    tester.view.physicalSize = const Size(1400, 900);
    await tester.pumpAndSettle();
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.text('Lunch?')));
    await tester.pumpAndSettle();

    final unseen = find.byWidgetPredicate(
      (w) => w is Visibility && !w.visible && w.maintainSize,
    );
    expect(unseen, findsOneWidget);
    final hidden = unseen.evaluate().single;
    bool isHidden(FocusNode node) {
      var inside = false;
      node.context?.visitAncestorElements((element) {
        inside = element == hidden;
        return !inside;
      });
      return inside;
    }

    expect(
      FocusManager.instance.rootScope.traversalDescendants.where(isHidden),
      isEmpty,
    );
    expect(
      find.semantics.byPredicate((node) => node.tooltip == 'Archive (E)'),
      findsOne,
    );
    semantics.dispose();
  });

  testWidgets('a row menu takes arrows, Enter and Escape', (tester) async {
    await show(tester, platform: TargetPlatform.linux);
    tester.view.physicalSize = const Size(1400, 900);
    await tester.pumpAndSettle();
    Future<void> openMenu() async {
      await tester.tap(find.text('Lunch?'), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      expect(find.text('Peek'), findsOneWidget);
    }

    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }

    await openMenu();
    await press(LogicalKeyboardKey.escape);
    expect(find.text('Peek'), findsNothing);

    await openMenu();
    await press(LogicalKeyboardKey.arrowDown);
    // Not settled: the opened message keeps loading.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Peek'), findsNothing);
    expect(find.byKey(const ValueKey('open-row-bar')), findsOneWidget);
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
