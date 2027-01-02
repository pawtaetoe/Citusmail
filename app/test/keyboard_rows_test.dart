// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Shortcut keys and the row in focus: a key never acts on a message other
// than the one the user sees it is on.

import 'package:citusmail/src/core/theme/citusmail_theme.dart';
import 'package:citusmail/src/core/widgets/ui/ui.dart';
import 'package:citusmail/src/features/compose/ui/compose_page.dart';
import 'package:citusmail/src/features/inbox/state/mail_controller.dart';
import 'package:citusmail/src/features/inbox/state/mail_location.dart';
import 'package:citusmail/src/features/inbox/ui/mail_shell.dart';
import 'package:citusmail/src/features/inbox/ui/message_list_pane.dart';
import 'package:citusmail/src/features/inbox/ui/message_tile.dart';
import 'package:citusmail/src/features/inbox/ui/row_focus.dart';
import 'package:citusmail/src/features/inbox/ui/selection_bar.dart';
import 'package:citusmail/src/features/reader/ui/reader_toolbar.dart';
import 'package:citusmail/src/features/settings/state/setting_id.dart';
import 'package:citusmail/src/features/settings/ui/settings_page.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';

import 'support/second_account.dart';
import 'support/settle.dart';
import 'support/test_app.dart';

void main() {
  late TestApp app;

  setUp(() async => app = await TestApp.create());
  tearDown(() => app.dispose());

  Set<String?> inbox() => {
    for (final m in app.store.messages.list(
      const MessageQuery.inbox(limit: 500),
    ))
      m.subject,
  };

  Future<MailController> show(
    WidgetTester tester, {
    double height = 900,
  }) async {
    tester.view.physicalSize = Size(1400, height);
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
    await settleMail(tester);
    return tester
        .widget<MessageListPane>(find.byType(MessageListPane))
        .controller;
  }

  void addMail(List<String> subjects, {int uid = 300}) {
    final box = app.store.mailboxes.inbox(app.store.accounts.all().first.id)!;
    app.store.messages.upsertSummaries(box.id, [
      for (final (i, subject) in subjects.indexed)
        MessageSummary(
          uid: uid + i,
          receivedAt: DateTime.utc(
            2026,
            12,
            1,
            12,
          ).subtract(Duration(minutes: i)),
          subject: subject,
          from: const MailAddress(localPart: 'pat', domain: 'x.example'),
        ),
    ]);
  }

  Finder row(String subject) => find.descendant(
    of: find.byType(MessageTile, skipOffstage: false),
    matching: find.text(subject, skipOffstage: false),
    skipOffstage: false,
  );

  /// Puts the focus on a row, without a key.
  Future<void> moveFocus(WidgetTester tester, String subject) async {
    Focus.of(tester.element(row(subject))).requestFocus();
    await tester.pump();
  }

  /// As the keyboard does it: with a ring.
  Future<void> focus(WidgetTester tester, String subject) async {
    await tester.sendKeyEvent(LogicalKeyboardKey.f6);
    await moveFocus(tester, subject);
  }

  Future<void> press(
    WidgetTester tester,
    LogicalKeyboardKey key, [
    String? character,
  ]) async {
    await tester.sendKeyEvent(key, character: character);
    await tester.pump();
    await tester.pump();
  }

  String? focused() => switch (FocusManager.instance.primaryFocus) {
    final RowFocusNode node => node.message.subject,
    _ => null,
  };

  Future<void> open(WidgetTester tester, String subject) async {
    await tester.tap(row(subject));
    await settleMail(tester);
  }

  /// The subjects in the list, from the top down.
  List<String?> order(MailController c) => [
    for (final m in c.list.visible) m.subject,
  ];

  testWidgets('E, X, S and U act on the ringed row, not the open message', (
    tester,
  ) async {
    final c = await show(tester);
    await open(tester, 'Lunch?');
    await focus(tester, 'Hello there');
    StoredMessage hello() => app.store.messages
        .list(const MessageQuery.inbox())
        .firstWhere((m) => m.subject == 'Hello there');
    final seen = hello().flags.seen;
    await press(tester, LogicalKeyboardKey.keyU);
    expect(hello().flags.seen, !seen);
    await press(tester, LogicalKeyboardKey.keyX);
    expect(c.selection.value, {hello().id});
    await press(tester, LogicalKeyboardKey.keyX);
    expect(c.selecting, isFalse);
    await press(tester, LogicalKeyboardKey.keyE);
    expect(inbox(), isNot(contains('Hello there')));
    expect(inbox(), contains('Lunch?'));
    expect(c.selected?.subject, 'Lunch?');
  });

  testWidgets('single-key shortcuts off: letters and symbols do nothing, '
      'Delete and Ctrl+Z still work', (tester) async {
    app.services.settings.singleKeyShortcuts = false;
    final c = await show(tester);
    await focus(tester, 'Hello there');
    final before = inbox();
    for (final (key, character) in [
      (LogicalKeyboardKey.keyE, null),
      (LogicalKeyboardKey.keyX, null),
      (LogicalKeyboardKey.digit3, '#'),
      (LogicalKeyboardKey.slash, '?'),
    ]) {
      await press(tester, key, character);
    }
    expect(inbox(), before);
    expect(c.selecting, isFalse);
    expect(find.text('Keyboard shortcuts'), findsNothing);

    expect(find.textContaining('Press ? for'), findsNothing);
    expect(find.text('/'), findsNothing);

    // The test account has no Trash: Delete says what it would do.
    await press(tester, LogicalKeyboardKey.delete);
    expect(find.textContaining('To delete it forever'), findsOneWidget);
    c.archive([
      app.store.messages
          .list(const MessageQuery.inbox())
          .firstWhere((m) => m.subject == 'Hello there'),
    ]);
    await tester.pump();
    expect(inbox(), isNot(contains('Hello there')));
    await press(tester, LogicalKeyboardKey.keyZ);
    expect(inbox(), isNot(contains('Hello there')), reason: 'Z alone is off');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await press(tester, LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(inbox(), contains('Hello there'));
    await settleMail(tester);

    // The command bar shows no key that does nothing; the help says why.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await press(tester, LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settleMail(tester);
    await tester.enterText(find.byType(TextField).last, 'keyboard shortcuts');
    await settleMail(tester);
    expect(find.text('?'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settleMail(tester);
    expect(find.textContaining('are turned off in Settings'), findsOneWidget);
  });

  group('the message actions', () {
    Iterable<String> tooltips(Type within) => [
      for (final element
          in find
              .descendant(
                of: find.byType(within),
                matching: find.byType(Tooltip),
              )
              .evaluate())
        ?(element.widget as Tooltip).message,
    ];

    const actions = [
      'Archive',
      'Move to Trash',
      'Snooze',
      'Move to folder',
      'Pin',
      'Mark as read',
    ];

    Future<MailController> showTea(WidgetTester tester) async {
      final old = addSecondAccount(
        app.store,
        folders: {'Trash', 'Archive'},
        subjects: ['Old'],
      ).single;
      // With a message id, so they can be snoozed.
      app.store.messages.upsertSummaries(old.mailboxId, [
        for (final (i, subject) in ['Choir', 'Tea'].indexed)
          MessageSummary(
            uid: 900 + i,
            messageId: '$subject@x.example',
            receivedAt: DateTime.utc(2026, 12),
            subject: subject,
            from: const MailAddress(localPart: 'pat', domain: 'x.example'),
          ),
      ]);
      return show(tester);
    }

    testWidgets('name their key only while single keys are on', (tester) async {
      await showTea(tester);
      await open(tester, 'Tea');
      final withKey = find.byWidgetPredicate(
        (w) => w is Tooltip && RegExp(r' \(.\)$').hasMatch(w.message ?? ''),
      );
      expect(tooltips(ReaderToolbar), contains('Archive (E)'));
      expect(find.byTooltip('New message (C)'), findsOneWidget);

      // Switched in Settings, with the mail behind it.
      app.services.settings.singleKeyShortcuts = false;
      await tester.pump();
      expect(withKey, findsNothing);
      expect(tooltips(ReaderToolbar), contains('Archive'));
      expect(find.byTooltip('New message'), findsOneWidget);

      app.services.settings.singleKeyShortcuts = true;
      await tester.pump();
      expect(tooltips(ReaderToolbar), contains('Archive (E)'));
    });

    testWidgets('come in one order, by one name', (tester) async {
      app.services.settings.singleKeyShortcuts = false;
      final c = await showTea(tester);
      final tea = c.list.visible.firstWhere((m) => m.subject == 'Tea');
      await tester.tap(row('Tea'), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      List<String> menu() => [
        for (final item in tester.widgetList<CitusMenuItem>(
          find.byType(CitusMenuItem),
        ))
          (item.child as Text).data!.replaceAll('…', ''),
      ];
      expect(menu().where(actions.contains), actions);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      c.toggleSelected(tea);
      await tester.pump();
      final shown = tooltips(SelectionBar);
      await tester.tap(
        find.descendant(
          of: find.byType(SelectionBar),
          matching: find.byTooltip('More'),
        ),
      );
      await tester.pumpAndSettle();
      expect([...shown, ...menu()].where(actions.contains), actions);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      c.clearSelection();
      await tester.pump();

      await open(tester, 'Choir');
      expect(tooltips(ReaderToolbar).where(actions.contains), [
        ...actions.take(5), // opened, so it is read
      ]);
    });
  });

  testWidgets('swiping to delete says Trash', (tester) async {
    addSecondAccount(app.store, folders: {'Trash'}, subjects: ['Tea']);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: CitusmailTheme.light(platform: TargetPlatform.android),
        home: MailShell(
          notifications: false,
          services: app.services,
          onAddAccount: () {},
          onAccountsChanged: () {},
        ),
      ),
    );
    await settleMail(tester);
    final swipe = await tester.startGesture(tester.getCenter(row('Lunch?')));
    for (var i = 0; i < 5; i++) {
      await swipe.moveBy(const Offset(-20, 0));
      await tester.pump();
    }
    expect(find.text('Trash'), findsOneWidget);
    expect(find.text('Delete'), findsNothing);
    await swipe.cancel();
    await tester.pumpAndSettle();
  });

  testWidgets('Settings turns single-key shortcuts off', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: CitusmailTheme.light(),
        home: SettingsPage(
          services: app.services,
          isAndroid: false,
          show: SettingId.singleKeys,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final row = find.widgetWithText(SwitchListTile, 'Single-key shortcuts');
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(row).value, isTrue);
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(row).value, isFalse);
    expect(app.services.settings.singleKeyShortcuts, isFalse);
  });

  testWidgets('for assistive technology Undo stays a minute, works to the '
      'end, and has a Close button', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(accessibleNavigation: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await show(tester);
    await focus(tester, 'Hello there');
    await press(tester, LogicalKeyboardKey.keyE);
    expect(inbox(), isNot(contains('Hello there')));
    expect(find.byTooltip('Close'), findsOneWidget);
    await tester.pump(const Duration(seconds: 50));
    expect(find.text('Undo'), findsOneWidget);
    // The server waits as long as Undo is offered.
    final held = app.services.actions.undoWindow;
    expect(held, const Duration(minutes: 1));
    await tester.tap(find.text('Undo'));
    await tester.pump();
    expect(inbox(), contains('Hello there'));
    await settleMail(tester);
  });

  testWidgets('a selection comes before the ringed row', (tester) async {
    final c = await show(tester);
    c.toggleSelected(c.list.visible.firstWhere((m) => m.subject == 'Lunch?'));
    await tester.pump();
    await focus(tester, 'Hello there');
    await press(tester, LogicalKeyboardKey.keyE);
    expect(inbox(), isNot(contains('Lunch?')));
    expect(inbox(), contains('Hello there'));
  });

  group('danger 1, no ring in sight:', () {
    for (final (name, key, character, shift) in [
      ('E', LogicalKeyboardKey.keyE, 'e', false),
      ('Shift and #', LogicalKeyboardKey.digit3, '#', true),
    ]) {
      testWidgets('$name means the open message', (tester) async {
        final bobs = addSecondAccount(
          app.store,
          folders: {'Trash', 'Archive'},
          subjects: ['Choir', 'Tea', 'Bikes'],
        );
        expect(bobs, hasLength(3));
        await show(tester);
        await open(tester, 'Tea');
        // Left on another row, as after a click.
        await moveFocus(tester, 'Choir');
        if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await press(tester, key, character);
        if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        expect(inbox(), isNot(contains('Tea')));
        expect(inbox(), containsAll(['Choir', 'Bikes']));
      });
    }
  });

  group('danger 2, scrolled away:', () {
    for (final (name, by) in [('just', 150.0), ('far', 3000.0)]) {
      testWidgets('$name out of view, the first key only shows the row', (
        tester,
      ) async {
        addMail([for (var i = 0; i < 80; i++) 'Note $i']);
        final c = await show(tester, height: 600);
        final first = c.list.visible.first;
        c.goTo(FolderLocation(first.mailboxId, first.accountId));
        await settleMail(tester);
        await open(tester, 'Note 3');
        await focus(tester, 'Note 1');
        final scroll = tester
            .state<ScrollableState>(
              find.ancestor(
                of: row('Note 1'),
                matching: find.byType(Scrollable),
              ),
            )
            .position;
        scroll.jumpTo(by);
        await tester.pump();
        await tester.pump();
        expect(row('Note 1').hitTestable(), findsNothing);

        final before = inbox();
        await press(tester, LogicalKeyboardKey.keyE);
        expect(inbox(), before);
        final now = focused()!;
        expect(row(now).hitTestable(), findsOne);
        if (name == 'just') expect(now, 'Note 1');

        await press(tester, LogicalKeyboardKey.keyE);
        expect(inbox(), before.difference({now}));
      });
    }
  });

  group('danger 3, the row leaves:', () {
    testWidgets('E moves on to the next row, then the one before', (
      tester,
    ) async {
      addMail(['Extra']);
      final c = await show(tester);
      final rows = order(c);
      await open(tester, rows.first!);
      final before = inbox();
      await focus(tester, rows[rows.length - 2]!);
      await press(tester, LogicalKeyboardKey.keyE);
      expect(focused(), rows.last);
      await press(tester, LogicalKeyboardKey.keyE);
      expect(focused(), rows[rows.length - 3]);
      expect(inbox(), before.difference({rows[rows.length - 2], rows.last}));
      expect(c.selected?.subject, rows.first);
    });

    for (final many in [false, true]) {
      testWidgets('Tab after E moves on, each time'
          '${many ? ', in a long list' : ''}', (tester) async {
        if (many) addMail([for (var i = 0; i < 60; i++) 'Extra $i']);
        final c = await show(tester, height: 600);
        final rows = order(c);
        await focus(tester, rows[1]!);
        await press(tester, LogicalKeyboardKey.keyE);
        for (var i = 0; i < 60; i++) {
          final before = FocusManager.instance.primaryFocus;
          await press(tester, LogicalKeyboardKey.tab);
          expect(tester.takeException(), isNull, reason: 'Tab ${i + 1}');
          expect(
            FocusManager.instance.primaryFocus,
            isNot(before),
            reason: 'Tab ${i + 1}, from $before',
          );
        }
      });
    }

    testWidgets('V moves on after its dialog', (tester) async {
      final c = await show(tester);
      final rows = order(c);
      await open(tester, rows.first!);
      await focus(tester, rows[1]!);
      await press(tester, LogicalKeyboardKey.keyV);
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(CitusDialog),
          matching: find.text('Projects'),
        ),
      );
      await tester.pumpAndSettle();
      expect(inbox(), isNot(contains(rows[1])));
      expect(focused(), rows[2]);
    });

    testWidgets('gone by itself, the first key does nothing', (tester) async {
      addMail(['Extra']);
      final c = await show(tester);
      final rows = order(c);
      await open(tester, rows.first!);
      await focus(tester, rows[2]!);
      // As a sync does, with no key.
      c.archive([c.list.visible[2]]);
      await tester.pump();
      await tester.pump();
      final before = inbox();
      await press(tester, LogicalKeyboardKey.keyE);
      expect(inbox(), before);
      expect(focused(), rows[3]);
      await press(tester, LogicalKeyboardKey.keyE);
      expect(inbox(), before.difference({rows[3]}));
    });

    testWidgets('new mail above it: still the same message', (tester) async {
      final c = await show(tester);
      await focus(tester, 'Hello there');
      addMail(['Just in']);
      c.list.refresh();
      await tester.pump();
      await tester.pump();
      expect(focused(), 'Hello there');
      await press(tester, LogicalKeyboardKey.keyE);
      expect(inbox(), isNot(contains('Hello there')));
      expect(inbox(), contains('Just in'));
    });
  });

  testWidgets('danger 4: J and K take the keyboard to the opened row', (
    tester,
  ) async {
    final c = await show(tester);
    final rows = order(c);
    await open(tester, rows.first!);
    await focus(tester, rows.last!);
    await press(tester, LogicalKeyboardKey.keyJ);
    await settleMail(tester);
    expect(c.selected?.subject, rows[1]);
    final before = inbox();
    await press(tester, LogicalKeyboardKey.keyE);
    expect(inbox(), before.difference({rows[1]}));
  });

  group('danger 5, R on another row:', () {
    testWidgets('opens it, then answers it; early typing does nothing', (
      tester,
    ) async {
      final c = await show(tester);
      await open(tester, 'Lunch?');
      await focus(tester, 'Hello there');
      final before = inbox();
      await press(tester, LogicalKeyboardKey.keyR);
      expect(c.selected?.subject, 'Hello there');
      expect(find.byType(ComposePage), findsNothing);
      await press(tester, LogicalKeyboardKey.keyE);
      await press(tester, LogicalKeyboardKey.delete);
      expect(inbox(), before);
      await settleMail(tester);
      await tester.pumpAndSettle();
      expect(find.byType(ComposePage), findsOne);
      expect(find.text('Re: Hello there'), findsWidgets);
    });

    testWidgets('writes nothing once another message opens', (tester) async {
      final c = await show(tester);
      await focus(tester, 'Hello there');
      await press(tester, LogicalKeyboardKey.keyR);
      await open(tester, 'Lunch?');
      await tester.pumpAndSettle();
      expect(c.selected?.subject, 'Lunch?');
      expect(find.byType(ComposePage), findsNothing);
    });
  });

  group('danger 6:', () {
    testWidgets('a held E takes only the ringed row', (tester) async {
      await show(tester);
      final before = inbox();
      await focus(tester, 'Lunch?');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyE);
      for (var i = 0; i < 3; i++) {
        await tester.pump();
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.keyE);
      }
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyE);
      await tester.pump();
      expect(inbox(), before.difference({'Lunch?'}));
    });

    testWidgets('Delete for good only explains, for the ringed row', (
      tester,
    ) async {
      // Alice has no Trash folder; Bob has, and his message is open.
      addSecondAccount(app.store, folders: {'Trash'}, subjects: ['Tea']);
      await show(tester);
      await open(tester, 'Tea');
      await focus(tester, 'Lunch?');
      final before = inbox();
      await press(tester, LogicalKeyboardKey.delete);
      expect(inbox(), before);
      expect(
        find.text('To delete it forever, open it and choose Delete forever.'),
        findsOne,
      );
      await focus(tester, 'Tea');
      await press(tester, LogicalKeyboardKey.delete);
      expect(inbox(), before.difference({'Tea'}));
    });
  });

  for (final shift in [false, true]) {
    testWidgets(
      '${shift ? 'Shift+F10' : 'Menu'} opens the ringed row\'s menu',
      (tester) async {
        final c = await show(tester);
        final rows = order(c);
        await open(tester, rows.first!);
        await focus(tester, rows[1]!);
        final before = inbox();
        Future<void> openMenu() async {
          if (shift) {
            await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
          }
          await press(
            tester,
            shift ? LogicalKeyboardKey.f10 : LogicalKeyboardKey.contextMenu,
          );
          if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
          await tester.pumpAndSettle();
        }

        await openMenu();
        expect(find.text('Move to folder…'), findsOne);
        expect(CitusMenu.hasKeyboard, isTrue);
        await press(tester, LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.text('Move to folder…'), findsNothing);
        expect(focused(), rows[1]);

        await openMenu();
        await tester.tap(find.widgetWithText(CitusMenuItem, 'Archive'));
        await tester.pumpAndSettle();
        expect(inbox(), before.difference({rows[1]}));
        expect(focused(), rows[2]);
      },
    );
  }
}
