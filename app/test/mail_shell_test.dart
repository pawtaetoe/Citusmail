// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:citusmail/src/core/theme/citusmail_theme.dart';
import 'package:citusmail/src/core/widgets/ui/ui.dart';
import 'package:citusmail/src/features/compose/ui/compose_page.dart';
import 'package:citusmail/src/features/inbox/state/mail_controller.dart';
import 'package:citusmail/src/features/inbox/ui/mail_shell.dart';
import 'package:citusmail/src/features/inbox/ui/message_tile.dart';
import 'package:citusmail/src/features/inbox/ui/sidebar.dart';
import 'package:citusmail/src/features/organise/ui/privacy_report_page.dart';
import 'package:citusmail/src/features/organise/ui/sender_cleanup_page.dart';
import 'package:citusmail/src/services/app_services.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';

import 'support/settle.dart';
import 'support/test_app.dart';

void main() {
  late TestApp app;
  late AppServices services;
  late MailStore store;

  setUp(() async {
    app = await TestApp.create();
    services = app.services;
    store = app.store;
  });

  tearDown(() => app.dispose());

  Future<void> show(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: CitusmailTheme.light(),
        home: MailShell(
          notifications: false,
          services: services,
          onAddAccount: () {},
          onAccountsChanged: () {},
        ),
      ),
    );
    await tester.pump();
  }

  /// Lets real isolates (worker, message parsing) finish.
  Future<void> settle(WidgetTester tester) => settleMail(tester);

  /// The avatar of a row from [sender]: a tap selects.
  Finder selectFrom(String sender) => find.byWidgetPredicate(
    (w) => w is Semantics && w.properties.label == 'Select $sender',
  );

  double top(WidgetTester tester, String text) =>
      tester.getTopLeft(find.text(text).first).dy;

  Finder inSidebar(String text) =>
      find.descendant(of: find.byType(Sidebar), matching: find.text(text));

  /// A folding header in the sidebar, by what screen readers hear.
  Finder fold(String label) => find.byWidgetPredicate(
    (w) =>
        w is Semantics && w.properties.label == label ||
        // An account's arrow.
        w is Tooltip && w.message == label,
  );

  /// The count shown on a folding header.
  Finder countOn(String header, int count) =>
      find.descendant(of: fold(header), matching: find.text('$count'));

  /// A second account, with an inbox (and [unread] unread messages in it)
  /// and a folder of its own.
  Account addBob({int unread = 0}) {
    final bob = store.accounts.add(
      NewAccount(
        email: 'bob@citusmail.test',
        username: 'bob@citusmail.test',
        imap: ServerSettings(
          host: 'mail.citusmail.test',
          port: 993,
          security: ConnectionSecurity.implicitTls,
        ),
        smtp: ServerSettings(
          host: 'mail.citusmail.test',
          port: 465,
          security: ConnectionSecurity.implicitTls,
        ),
      ),
    );
    final boxes = store.mailboxes.replaceAll(bob.id, [
      ImapMailboxInfo(
        encodedName: 'INBOX',
        delimiter: '/',
        attributes: const {},
      ),
      ImapMailboxInfo(
        encodedName: 'Bob Projects',
        delimiter: '/',
        attributes: const {},
      ),
    ]);
    store.messages.upsertSummaries(boxes.firstWhere((b) => b.isInbox).id, [
      for (var i = 0; i < unread; i++)
        MessageSummary(
          uid: 500 + i,
          receivedAt: DateTime.utc(2026, 11, 1, 9, i),
          subject: 'For Bob ${i + 1}',
          from: const MailAddress(
            localPart: 'school',
            domain: 'district.example',
          ),
        ),
    ]);
    return bob;
  }

  testWidgets('wide: sidebar, Smart Inbox accordion, reader', (tester) async {
    await show(tester, const Size(1400, 900));

    // Sidebar.
    for (final folder in ['Pins', 'Sent', 'Archive', 'Projects']) {
      expect(find.text(folder), findsOneWidget, reason: folder);
    }

    // Every section with mail, in order.
    for (final title in [
      'Pinned',
      'Important',
      'General',
      'Notifications',
      'Newsletters',
    ]) {
      expect(find.text(title), findsOneWidget, reason: title);
    }
    expect(top(tester, 'Pinned') < top(tester, 'Important'), isTrue);
    expect(top(tester, 'Important') < top(tester, 'General'), isTrue);
    expect(top(tester, 'Keep this') < top(tester, 'Lunch?'), isTrue);
    expect(
      top(tester, 'Lunch?') < top(tester, 'Hello there'),
      isTrue,
      reason: 'Carol is important',
    );

    // Notifications and Newsletters start collapsed, naming their senders.
    expect(find.text('Weekly deals'), findsNothing);
    expect(
      find.text('Shop'),
      findsOneWidget,
      reason: 'sender shown on the collapsed header',
    );
    await tester.tap(find.text('Newsletters'));
    await tester.pump();
    await tester.pumpAndSettle(); // unfolded
    expect(find.text('Weekly deals'), findsOneWidget);
    await tester.tap(find.text('Newsletters'));
    await tester.pump();
    await tester.pumpAndSettle(); // folded
    expect(find.text('Weekly deals'), findsNothing);
    expect(
      store.settings.read('ui.collapsedSections'),
      contains('newsletters'),
    );

    // Open a message: safe body, blocked tracker, read.
    await tester.tap(find.text('Hello there'));
    await settle(tester);
    expect(find.textContaining('Visible', findRichText: true), findsWidgets);
    expect(
      find.textContaining('Blocked a tracker that would tell tracker.example'),
      findsOneWidget,
    );
    expect(
      store.messages
          .list(const MessageQuery.inbox())
          .firstWhere((m) => m.subject == 'Hello there')
          .flags
          .seen,
      isTrue,
    );

    // A link asks before opening anything.
    final link = find.textContaining('a link', findRichText: true).last;
    await tester.tapAt(tester.getTopLeft(link) + const Offset(8, 8));
    await tester.pumpAndSettle();
    expect(find.text('Open this link?'), findsOneWidget);
    expect(find.text('shop.example'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    // Pin from the reader moves it to Pinned.
    await tester.tap(find.byTooltip('Pin (S)'));
    await tester.pump();
    expect(top(tester, 'Hello there') < top(tester, 'Important'), isTrue);
  });

  testWidgets('sidebar: mail places, accounts, then the feature groups', (
    tester,
  ) async {
    // Tablets have the sidebar in a drawer (phones: see phone_tabs_test).
    for (final (size, drawer) in [
      // Tall enough for every row unfolded.
      (const Size(1400, 1000), false),
      (const Size(800, 960), true),
    ]) {
      await show(tester, size);
      if (drawer) {
        await tester.tap(find.byTooltip('Folders'));
        await tester.pumpAndSettle();
      }
      // The groups start folded.
      for (final page in ['Paid subscriptions', 'Clean up', 'Privacy report']) {
        expect(find.text(page), findsNothing, reason: page);
      }
      await tester.tap(fold('Show Found in your mail'));
      await tester.pumpAndSettle();
      await tester.tap(fold('Show Tools'));
      await tester.pumpAndSettle();
      final order = [
        'Inbox',
        'Pins',
        'Calendar',
        'alice@citusmail.test',
        'Sent',
        'Projects',
        'Found in your mail',
        'Paid subscriptions',
        'Deliveries',
        'Trips',
        'Appointments',
        'Events',
        'Website accounts',
        'Tools',
        'Clean up',
        'Privacy report',
      ];
      for (final label in order) {
        expect(find.text(label), findsWidgets, reason: label);
      }
      // Top to bottom, within the sidebar.
      for (var i = 1; i < order.length; i++) {
        expect(
          top(tester, order[i - 1]) < top(tester, order[i]),
          isTrue,
          reason: '${order[i - 1]} above ${order[i]}',
        );
      }
      // In search (Files) now.
      expect(find.text('Attachments'), findsNothing);
      // Fold them again for the next size.
      await tester.tap(fold('Hide Found in your mail'));
      await tester.pumpAndSettle();
      await tester.tap(fold('Hide Tools'));
      await tester.pumpAndSettle();
    }
  });

  testWidgets('an account folds away even with one of its folders open', (
    tester,
  ) async {
    addBob();
    await show(tester, const Size(1400, 900));

    // Alice's block: open it, show Projects.
    await tester.tap(fold('Show folders of alice@citusmail.test'));
    await tester.pumpAndSettle();
    expect(find.text('Archive'), findsOneWidget);
    await tester.tap(find.text('Projects'));
    await settle(tester);

    // Folding it away works; the folder being shown stays in sight.
    await tester.tap(fold('Hide folders of alice@citusmail.test'));
    await tester.pumpAndSettle();
    expect(fold('Show folders of alice@citusmail.test'), findsOneWidget);
    expect(find.text('Archive'), findsNothing);
    expect(find.text('Projects'), findsWidgets);

    // And it opens again.
    await tester.tap(fold('Show folders of alice@citusmail.test'));
    await tester.pumpAndSettle();
    expect(find.text('Archive'), findsOneWidget);
  });

  testWidgets('Not spam moves a message from Spam back to the inbox', (
    tester,
  ) async {
    final account = store.accounts.all().single;
    final boxes = store.mailboxes.forAccount(account.id);
    final junk = boxes.firstWhere((b) => b.specialUse == SpecialUse.junk);
    final inbox = store.mailboxes.inbox(account.id)!;
    store.messages.upsertSummaries(junk.id, [
      MessageSummary(
        uid: 70,
        receivedAt: DateTime.utc(2026, 11, 6, 15, 38),
        subject: 'test from my other address',
        from: const MailAddress(localPart: 'me', domain: 'other.example'),
      ),
    ]);
    await show(tester, const Size(1400, 900));
    await tester.tap(find.text('Spam'));
    await settle(tester);
    await tester.tap(find.text('test from my other address'));
    await settle(tester);
    await tester.tap(find.byTooltip('Not spam'));
    await settle(tester);
    expect(find.text('Not spam. Moved to Inbox.'), findsOneWidget);
    expect(find.text('test from my other address'), findsNothing);
    // Queued for the server: from Spam to the inbox (how the provider
    // learns it isn't spam).
    final moves = store.outbox
        .all(account.id)
        .map((e) => e.action)
        .whereType<MoveAction>();
    expect(moves.single.mailboxId, junk.id);
    expect(moves.single.targetMailboxId, inbox.id);

    // Mail outside Spam has no such button.
    await tester.tap(find.text('Inbox').first);
    await settle(tester);
    await tester.tap(find.text('Lunch?').first);
    await settle(tester);
    expect(find.byTooltip('Not spam'), findsNothing);
  });

  testWidgets('archive: the next message opens, and Undo brings it back', (
    tester,
  ) async {
    await show(tester, const Size(1400, 900));
    await tester.tap(find.text('Lunch?'));
    await settle(tester);
    await tester.tap(find.byTooltip('Archive (E)').last);
    await tester.pump();
    expect(find.text('Archived'), findsOneWidget);
    expect(find.text('Lunch?'), findsNothing);
    await settle(tester);
    // The message below it is open now.
    expect(find.textContaining('Visible', findRichText: true), findsWidgets);

    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('Undo'));
    await tester.pump();
    expect(find.text('Lunch?'), findsOneWidget);
    final inbox = store.mailboxes.inbox(store.accounts.all().single.id)!;
    expect(
      store.outbox
          .all(inbox.accountId)
          .whereType<OutboxEntry>()
          .where((e) => e.action is MoveAction),
      isEmpty,
    );
  });

  testWidgets('notices with Undo close by themselves, or with their X', (
    tester,
  ) async {
    await show(tester, const Size(1400, 900));
    await tester.tap(find.text('Lunch?'));
    await settle(tester);
    await tester.tap(find.byTooltip('Archive (E)').last);
    await tester.pump();
    expect(find.text('Archived'), findsOneWidget);
    final closeNotice = find.descendant(
      of: find.byType(SnackBar),
      matching: find.byIcon(Icons.close),
    );
    expect(closeNotice, findsOneWidget);
    // Gone after its few seconds, Undo or not.
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(find.text('Archived'), findsNothing);

    // The next one closes with its X.
    await tester.tap(find.byTooltip('Archive (E)').last);
    await tester.pump();
    expect(find.text('Archived'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 500)); // slid in
    await tester.tap(closeNotice);
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
    expect(find.text('Archived'), findsNothing);
  });

  test('Gmail: archiving goes to All Mail when there is no Archive', () {
    final accountId = store.accounts.all().single.id;
    final inbox = store.mailboxes.inbox(accountId)!;
    final message = store.messages
        .list(MessageQuery(mailboxIds: [inbox.id]))
        .first;
    final controller = MailController(services);
    addTearDown(controller.dispose);
    expect(controller.archiveFor(message)?.name, 'Archive');

    store.mailboxes.replaceAll(accountId, [
      ImapMailboxInfo(encodedName: 'INBOX', delimiter: '/', attributes: {}),
      ImapMailboxInfo(
        encodedName: '[Gmail]/All Mail',
        delimiter: '/',
        attributes: {r'\All'},
      ),
    ]);
    expect(controller.archiveFor(message)?.specialUse, SpecialUse.all);
  });

  testWidgets('keyboard: J/K move, U toggles read, E archives, ? helps', (
    tester,
  ) async {
    await show(tester, const Size(1400, 900));
    await tester.sendKeyEvent(LogicalKeyboardKey.keyJ);
    await settle(tester);
    expect(find.text('Keep this'), findsWidgets, reason: 'first message open');
    await tester.sendKeyEvent(LogicalKeyboardKey.keyJ);
    await settle(tester);
    final carol = store.messages
        .list(const MessageQuery.inbox())
        .firstWhere((m) => m.subject == 'Lunch?');
    expect(carol.flags.seen, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyU);
    await tester.pump();
    expect(store.messages.byId(carol.id)!.flags.seen, isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyE);
    await tester.pump();
    expect(find.text('Archived'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.slash, character: '?');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Keyboard shortcuts'), findsOneWidget);
    await tester.tap(find.text('Done'));
    await tester.pump(const Duration(milliseconds: 400));
  });

  List<String?> inbox() => [
    for (final m in store.messages.list(const MessageQuery.inbox())) m.subject,
  ];

  MailController shellController(WidgetTester tester) =>
      tester.widget<MessageTile>(find.byType(MessageTile).first).controller;

  testWidgets('keyboard: a held E archives once; a held J keeps moving', (
    tester,
  ) async {
    await show(tester, const Size(1400, 900));
    await tester.tap(find.text('Lunch?'));
    await settle(tester);
    final before = inbox().length;
    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyE);
    for (var i = 0; i < 3; i++) {
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.keyE);
    }
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyE);
    await tester.pump();
    expect(inbox(), hasLength(before - 1));
    expect(inbox(), isNot(contains('Lunch?')));

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyJ);
    await settle(tester);
    final first = shellController(tester).selected;
    expect(first, isNotNull);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.keyJ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyJ);
    await settle(tester);
    final next = shellController(tester).selected;
    expect(next, isNotNull);
    expect(next!.id, isNot(first!.id));
  });

  testWidgets('keyboard: Enter opens the row in focus, numpad Enter too', (
    tester,
  ) async {
    await show(tester, const Size(1400, 900));
    // No row in focus: numpad Enter opens the first, as Enter does.
    await tester.sendKeyEvent(LogicalKeyboardKey.numpadEnter);
    await settle(tester);
    final first = shellController(tester).selected;
    expect(first, isNotNull);
    expect(first!.subject, isNot('Lunch?'));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    for (final (subject, key) in [
      ('Lunch?', LogicalKeyboardKey.enter),
      ('Hello there', LogicalKeyboardKey.numpadEnter),
    ]) {
      Focus.of(tester.element(find.text(subject))).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(key);
      await settle(tester);
      expect(shellController(tester).selected?.subject, subject);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
    }
  });

  testWidgets('keyboard: Z and Ctrl+Z undo, while Undo shows', (tester) async {
    await show(tester, const Size(1400, 900));
    for (final ctrl in [false, true]) {
      await tester.tap(find.text('Lunch?'));
      await settle(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyE);
      await tester.pump();
      expect(find.text('Archived'), findsOneWidget);
      expect(inbox(), isNot(contains('Lunch?')));
      if (ctrl) await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
      if (ctrl) await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(inbox(), contains('Lunch?'), reason: 'ctrl: $ctrl');
      expect(find.text('Archived'), findsNothing);
      expect(shellController(tester).undoNotice, isNull);
    }

    // Once Undo is gone, Z does nothing.
    await tester.tap(find.text('Lunch?'));
    await settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyE);
    await tester.pump();
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(find.text('Archived'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.pump();
    expect(inbox(), isNot(contains('Lunch?')));
  });

  testWidgets('a waiting "Sent" doesn\'t hold back the next Undo', (
    tester,
  ) async {
    await show(tester, const Size(1400, 900));
    await tester.tap(find.text('Lunch?'));
    await settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyE);
    await settle(tester);
    shellController(tester).onSendStatus!('It is sent');
    await tester.pump();

    // The next message opened by itself.
    expect(shellController(tester).selected?.subject, 'Hello there');
    await tester.sendKeyEvent(LogicalKeyboardKey.keyE);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Archived'), findsOneWidget);
    expect(find.text('It is sent'), findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(inbox(), contains('Hello there'));
    expect(inbox(), isNot(contains('Lunch?')));
    // No second Undo for what is already undone.
    expect(find.text('Archived'), findsNothing);
    await tester.pump(const Duration(seconds: 10)); // its timers run out
  });

  testWidgets('keyboard: an open menu keeps the keys from the mail behind it', (
    tester,
  ) async {
    await show(tester, const Size(1400, 900));
    // Archived first, so Undo is there for Z; the next message opens.
    await tester.tap(find.text('Keep this'));
    await settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyE);
    await settle(tester);
    final before = inbox();
    final open = shellController(tester).selected!;
    expect(open.subject, 'Lunch?');

    await tester.tap(find.text('Hello there'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    for (final (key, character) in [
      (LogicalKeyboardKey.keyE, 'e'),
      (LogicalKeyboardKey.keyU, 'u'),
      (LogicalKeyboardKey.keyS, 's'),
      (LogicalKeyboardKey.keyX, 'x'),
      (LogicalKeyboardKey.keyV, 'v'),
      (LogicalKeyboardKey.keyB, 'b'),
      (LogicalKeyboardKey.keyJ, 'j'),
      (LogicalKeyboardKey.keyK, 'k'),
      (LogicalKeyboardKey.keyR, 'r'),
      (LogicalKeyboardKey.keyA, 'a'),
      (LogicalKeyboardKey.keyF, 'f'),
      (LogicalKeyboardKey.keyC, 'c'),
      (LogicalKeyboardKey.keyZ, 'z'),
      (LogicalKeyboardKey.digit3, '#'),
      (LogicalKeyboardKey.slash, '/'),
      (LogicalKeyboardKey.slash, '?'),
      (LogicalKeyboardKey.delete, null),
    ]) {
      await tester.sendKeyEvent(key, character: character);
      await tester.pump(const Duration(milliseconds: 400));
      final why = character ?? key.keyLabel;
      expect(find.text('Move to folder…'), findsOne, reason: why);
      expect(inbox(), before, reason: why);
      final now = shellController(tester);
      expect(now.selected?.id, open.id, reason: why);
      expect(now.selecting, isFalse, reason: why);
      final stored = store.messages.byId(open.id)!.flags;
      expect((stored.seen, stored.flagged), (true, false), reason: why);
      expect(find.byType(CitusDialog), findsNothing, reason: why);
      expect(find.byType(ComposePage), findsNothing, reason: why);
    }

    // Its own keys still work: the first item is "Open".
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    await tester.pumpAndSettle();
    expect(find.text('Move to folder…'), findsNothing);
    expect(shellController(tester).selected?.subject, 'Hello there');
    await tester.sendKeyEvent(LogicalKeyboardKey.keyE);
    await tester.pump();
    expect(inbox(), isNot(contains('Hello there')), reason: 'keys are back');
  });

  testWidgets('keyboard: letters work with Caps Lock on', (tester) async {
    await show(tester, const Size(1400, 900));
    await tester.tap(find.text('Lunch?'));
    await settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyE, character: 'E');
    await tester.pump();
    expect(find.text('Archived'), findsOneWidget);
    expect(inbox(), isNot(contains('Lunch?')));
  });

  testWidgets('without a Trash folder, delete asks first: it is for good', (
    tester,
  ) async {
    // The test account's server names no Trash folder: deleting there
    // removes mail for good.
    final accountId = store.accounts.all().single.id;
    expect(store.mailboxes.bySpecialUse(accountId, SpecialUse.trash), isNull);
    await show(tester, const Size(1400, 900));
    await tester.tap(find.text('Lunch?'));
    await settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.pump();
    expect(find.text('Moved to Trash'), findsNothing);
    expect(
      store.messages
          .list(const MessageQuery.inbox())
          .where((m) => m.subject == 'Lunch?'),
      hasLength(1),
    );
    expect(find.byTooltip('Move to Trash (#)'), findsNothing);
    await tester.tap(find.byTooltip('Delete forever'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Delete forever?'), findsOneWidget);
    expect(
      tester
          .widget<CitusButton>(find.widgetWithText(CitusButton, 'Delete'))
          .variant,
      CitusButtonVariant.destructive,
    );
  });

  testWidgets('shortcuts never fire while typing', (tester) async {
    await show(tester, const Size(1400, 900));
    await tester.tap(find.byType(TextField).first);
    await tester.enterText(find.byType(TextField).first, 'e');
    await tester.sendKeyEvent(LogicalKeyboardKey.keyE);
    await tester.pump();
    expect(find.text('Archived'), findsNothing);
  });

  testWidgets('select several messages and act on all of them', (tester) async {
    await show(tester, const Size(1400, 900));
    // Touch: a tap on the avatar selects (tests run as Android).
    await tester.tap(selectFrom('Carol'));
    await tester.pump();
    expect(find.text('1 selected'), findsOneWidget);
    await tester.tap(
      find.text('Hello there'),
    ); // in selection mode, taps select
    await tester.pump();
    expect(find.text('2 selected'), findsOneWidget);
    await tester.tap(find.byTooltip('More').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mark as read (U)'));
    await tester.pumpAndSettle();
    expect(find.text('Marked as read (2)'), findsOneWidget);
    expect(find.textContaining('selected'), findsNothing);
    final inbox = store.messages.list(const MessageQuery.inbox());
    for (final subject in ['Lunch?', 'Hello there']) {
      expect(
        inbox.firstWhere((m) => m.subject == subject).flags.seen,
        isTrue,
        reason: subject,
      );
    }
  });

  testWidgets('the inbox is always the Smart Inbox', (tester) async {
    await show(tester, const Size(1400, 900));
    expect(find.text('Classic'), findsNothing);
    expect(find.text('Pinned'), findsOneWidget);
    // Another view and back: still sections.
    await tester.tap(find.text('Archive'));
    await tester.pump();
    expect(find.text('Pinned'), findsNothing);
    await tester.tap(find.byTooltip('Back to Inbox'));
    await tester.pump();
    expect(find.text('Pinned'), findsOneWidget);
  });

  testWidgets('Pinned says how many more are pinned in other folders', (
    tester,
  ) async {
    // The Inbox's Pinned section is the pinned mail still in the Inbox;
    // Pins also lists what was pinned and then archived.
    final account = store.accounts.all().single.id;
    final archive = store.mailboxes
        .forAccount(account)
        .firstWhere((b) => b.encodedName == 'Archive');
    store.messages.upsertSummaries(archive.id, [
      for (var i = 0; i < 2; i++)
        MessageSummary(
          uid: 50 + i,
          receivedAt: DateTime.utc(2026, 9, 1, i),
          subject: 'Archived pin $i',
          from: MailAddress(localPart: 'a$i', domain: 'x.example'),
          flags: MessageFlags.fromImap([r'\Flagged']),
        ),
    ]);
    await show(tester, const Size(1400, 900));
    await tester.pump();
    expect(find.text('2 more pinned elsewhere · See all pins'), findsOneWidget);
    expect(find.text('Archived pin 0'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('see-all-pins')));
    await tester.pumpAndSettle();
    expect(find.text('Keep this'), findsOneWidget);
    expect(find.text('Archived pin 0'), findsOneWidget);
    expect(find.text('Archived pin 1'), findsOneWidget);
  });

  testWidgets('narrow: one pane at a time, back returns to the list', (
    tester,
  ) async {
    await show(tester, const Size(400, 800));
    expect(find.byType(Sidebar), findsNothing, reason: 'Folders is a tab');
    await tester.tap(find.text('Hello there'));
    await settle(tester);
    await tester.pumpAndSettle(); // grown into the message
    expect(find.byTooltip('Back (Esc)'), findsOneWidget);
    expect(find.text('Lunch?'), findsNothing);
    await tester.tap(find.byTooltip('Back (Esc)'));
    await tester.pump();
    expect(find.text('Lunch?'), findsOneWidget);

    await tester.tap(find.text('Pins'));
    await tester.pumpAndSettle();
    expect(find.text('Keep this'), findsOneWidget);
    expect(find.text('Lunch?'), findsNothing);
  });

  testWidgets('codes: own section, code in the row, five per section', (
    tester,
  ) async {
    final inbox = store.mailboxes.inbox(store.accounts.all().single.id)!;
    store.messages.upsertSummaries(inbox.id, [
      MessageSummary(
        uid: 20,
        receivedAt: DateTime.utc(2026, 10, 20, 8),
        subject: 'Your verification code',
        from: const MailAddress(localPart: 'no-reply', domain: 'bank.example'),
        category: MessageCategory.codes,
        code: '482913',
      ),
      for (var i = 0; i < 8; i++)
        MessageSummary(
          uid: 30 + i,
          receivedAt: DateTime.utc(2026, 10, 1, i),
          subject: 'Older general $i',
          from: MailAddress(localPart: 'p$i', domain: 'x.example'),
        ),
    ]);
    await show(tester, const Size(1400, 1400));

    expect(find.text('Verification'), findsOneWidget);
    expect(top(tester, 'Pinned') < top(tester, 'Verification'), isTrue);
    expect(top(tester, 'Verification') < top(tester, 'Important'), isTrue);

    // The code instead of the preview; a tap copies it, marked sensitive
    // (through the clipboard plugin, as the test platform is Android).
    expect(find.text('482913'), findsOneWidget);
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    Map<Object?, Object?>? pluginCall;
    const plugin = MethodChannel('citusmail/background-clipboard');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(plugin, (
      call,
    ) async {
      if (call.method == 'copy') pluginCall = call.arguments as Map;
      return true;
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        plugin,
        null,
      ),
    );
    await tester.tap(find.byKey(const ValueKey('copy-code-482913')));
    await tester.pump();
    expect(copied, isNull, reason: 'not through the plain clipboard');
    expect(pluginCall, isNotNull);
    expect(pluginCall!['text'], '482913');
    expect(pluginCall!['sensitive'], isTrue);
    expect(find.text('Copied 482913'), findsOneWidget);
    expect(
      store.messages
          .list(const MessageQuery.inbox())
          .firstWhere((m) => m.subject == 'Your verification code')
          .flags
          .seen,
      isFalse,
      reason: 'copying does not open the message',
    );

    // An open section shows five messages first. General has 9: Hello
    // there, then the older ones, newest first.
    expect(find.text('Older general 4'), findsOneWidget);
    expect(find.text('Older general 3'), findsNothing);
    expect(find.text('Show more (4 more)'), findsOneWidget);
  });

  testWidgets('show original, and forward the whole message as an .eml', (
    tester,
  ) async {
    await show(tester, const Size(1400, 900));
    await tester.tap(find.text('Hello there'));
    await settle(tester);

    // Seldom needed, so under More.
    expect(find.byTooltip('Show original'), findsNothing);
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Show original'));
    await tester.pumpAndSettle();
    expect(find.text('Original message'), findsOneWidget);
    expect(find.textContaining('Subject:'), findsOneWidget);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Forward as attachment'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Hello there.eml'), findsOneWidget);
  });

  testWidgets('several accounts: each folds away, remembered', (tester) async {
    final bob = addBob(unread: 3);
    final alice = store.accounts.all().first;
    await show(tester, const Size(1400, 900));

    // Folded: a heading, each account's header with its unread count, no
    // folders.
    expect(find.text('Accounts'), findsOneWidget);
    expect(find.text('alice@citusmail.test'), findsWidgets);
    expect(find.text('bob@citusmail.test'), findsWidgets);
    expect(find.text('Bob Projects'), findsNothing);
    expect(find.text('Archive'), findsNothing);
    final controller = MailController(services);
    addTearDown(controller.dispose);
    final aliceUnread = controller.counts.value.perAccountUnread[alice.id]!;
    expect(aliceUnread, greaterThan(0));
    expect(countOn('Inbox of bob@citusmail.test', 3), findsOneWidget);
    expect(
      countOn('Inbox of alice@citusmail.test', aliceUnread),
      findsOneWidget,
    );
    expect(
      tester
          .widget<Semantics>(fold('Inbox of bob@citusmail.test'))
          .properties
          .value,
      '3 unread',
    );
    // One status line instead of a row per account.
    expect(find.text('Up to date'), findsNothing);
    // The top Inbox is every account's, as one Smart Inbox.
    expect(inSidebar('Inbox'), findsOneWidget);

    // Open Bob's block: his inbox (its count moves there) and folders, not
    // Alice's.
    await tester.tap(fold('Show folders of bob@citusmail.test'));
    await tester.pumpAndSettle();
    expect(find.text('Bob Projects'), findsOneWidget);
    expect(find.text('Archive'), findsNothing);
    expect(inSidebar('Inbox'), findsNWidgets(2));
    expect(countOn('Inbox of bob@citusmail.test', 3), findsNothing);
    expect(store.settings.read('ui.openAccounts'), '${bob.id}');

    // Bob's Inbox is his Smart Inbox alone.
    await tester.tap(inSidebar('Inbox').last);
    await settle(tester);
    expect(find.text('For Bob 1'), findsOneWidget);
    expect(find.text('Lunch?'), findsNothing);

    // Remembered on the next start; folded, his inbox, being shown, stays
    // in sight.
    await show(tester, const Size(1400, 900));
    expect(find.text('Bob Projects'), findsOneWidget);
    await tester.tap(fold('Hide folders of bob@citusmail.test'));
    await tester.pumpAndSettle();
    expect(find.text('Bob Projects'), findsNothing);
    expect(store.settings.read('ui.openAccounts'), '');
  });

  testWidgets('one account: its folders under its address, nothing folds', (
    tester,
  ) async {
    await show(tester, const Size(1400, 900));
    // No "Accounts" heading, no second Inbox, no fold on the account.
    expect(find.text('Accounts'), findsNothing);
    expect(inSidebar('Inbox'), findsOneWidget);
    expect(find.text('alice@citusmail.test'), findsOneWidget);
    expect(fold('Show folders of alice@citusmail.test'), findsNothing);
    expect(fold('Hide folders of alice@citusmail.test'), findsNothing);
    for (final folder in ['Sent', 'Drafts', 'Archive', 'Spam', 'Projects']) {
      expect(find.text(folder), findsOneWidget, reason: folder);
    }
    // Its menu is there.
    await tester.tap(find.byTooltip(RegExp('^Options for ')));
    await tester.pumpAndSettle();
    expect(find.text('New folder'), findsOneWidget);
    expect(find.text('Update password'), findsOneWidget);
    expect(find.text('Remove account'), findsOneWidget);
  });

  testWidgets('feature groups: folded at first, open, remembered', (
    tester,
  ) async {
    await show(tester, const Size(1400, 900));
    expect(fold('Show Found in your mail'), findsOneWidget);
    expect(fold('Show Tools'), findsOneWidget);
    expect(find.text('Paid subscriptions'), findsNothing);
    expect(find.text('Clean up'), findsNothing);

    // Open Tools only.
    await tester.tap(find.text('Tools'));
    await tester.pumpAndSettle();
    expect(find.text('Clean up'), findsOneWidget);
    expect(find.text('Privacy report'), findsOneWidget);
    expect(find.text('Paid subscriptions'), findsNothing);
    expect(
      tester.widget<Semantics>(fold('Hide Tools')).properties.expanded,
      isTrue,
    );
    expect(store.settings.read('ui.openSidebarGroups'), 'tools');

    // Remembered on the next start.
    await show(tester, const Size(1400, 900));
    expect(find.text('Clean up'), findsOneWidget);
    expect(find.text('Paid subscriptions'), findsNothing);

    // Keyboard: Enter and Space open and fold the focused header.
    final inHeader = find
        .descendant(
          of: fold('Show Found in your mail'),
          matching: find.byType(Row),
        )
        .first;
    Focus.of(tester.element(inHeader)).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('Paid subscriptions'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(find.text('Paid subscriptions'), findsNothing);
    // Enter worked the header, not the mail shortcut (open a message).
    expect(find.text('Select a message to read it'), findsOneWidget);
  });

  testWidgets('Tools: Clean up and the Privacy report open from the sidebar', (
    tester,
  ) async {
    // Phones: on the Tools tab.
    for (final (size, phone) in [
      (const Size(1400, 900), false),
      (const Size(400, 860), true),
    ]) {
      await show(tester, size);
      Future<void> openTools() async {
        if (phone) {
          await tester.tap(find.byTooltip('Found in your mail, and tools'));
          await tester.pumpAndSettle();
          await tester.scrollUntilVisible(
            find.text('Privacy report'),
            120,
            scrollable: find.byType(Scrollable).last,
          );
          return;
        }
        if (find.text('Clean up').evaluate().isEmpty) {
          await tester.tap(find.text('Tools'));
          await tester.pumpAndSettle();
        }
      }

      // The pages count in the background; only the way there matters.
      Future<void> open() async {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
      }

      await openTools();
      await tester.tap(find.text('Clean up'));
      await open();
      expect(find.byType(SenderCleanupPage), findsOneWidget);
      await tester.pageBack();
      await open();

      await openTools();
      await tester.tap(find.text('Privacy report'));
      await open();
      expect(find.byType(PrivacyReportPage), findsOneWidget);
      await tester.pageBack();
      await open();
    }
  });

  testWidgets('thousands of messages: only what is on screen is built', (
    tester,
  ) async {
    // A folder shows one long list, loaded a page at a time.
    final archive = store.mailboxes
        .forAccount(store.accounts.all().single.id)
        .firstWhere((b) => b.encodedName == 'Archive');
    store.messages.upsertSummaries(archive.id, [
      for (var i = 100; i < 3100; i++)
        MessageSummary(
          uid: i,
          receivedAt: DateTime.utc(2025, 1, 1).add(Duration(minutes: i)),
          subject: 'Bulk $i',
          from: MailAddress(localPart: 'p$i', domain: 'x.example'),
        ),
    ]);
    await show(tester, const Size(1400, 900));
    await tester.tap(find.text('Archive'));
    await tester.pump();
    final built = find.byType(MessageTile).evaluate().length;
    expect(built, lessThan(30), reason: 'built $built rows for 3000 messages');
    // Scrolling far down loads more pages and still builds only a screenful.
    await tester.drag(
      find.byType(CustomScrollView).first,
      const Offset(0, -20000),
    );
    await tester.pump();
    expect(find.byType(MessageTile).evaluate().length, lessThan(30));
  });

  testWidgets('older mail that fails to load offers a retry, not a spinner', (
    tester,
  ) async {
    final archive = store.mailboxes
        .forAccount(store.accounts.all().single.id)
        .firstWhere((b) => b.encodedName == 'Archive');
    store.messages.upsertSummaries(archive.id, [
      for (var i = 100; i < 103; i++)
        MessageSummary(
          uid: i,
          receivedAt: DateTime.utc(2025, 1, 1).add(Duration(minutes: i)),
          subject: 'Kept $i',
          from: MailAddress(localPart: 'p$i', domain: 'x.example'),
        ),
    ]);
    await show(tester, const Size(1400, 900));
    await tester.tap(find.text('Archive'));
    await tester.pump();
    // Offline here: the server can't be reached.
    await tester.tap(find.text('Load older messages'));
    await settle(tester);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text("Couldn't load older messages."), findsOneWidget);
    expect(find.text('No older messages'), findsNothing);

    await tester.tap(find.text('Try again'));
    await tester.pump();
    expect(find.text("Couldn't load older messages."), findsNothing);
    await settle(tester);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('Try again'), findsOneWidget);
  });

  testWidgets('search finds stored mail', (tester) async {
    await show(tester, const Size(1400, 900));
    await tester.enterText(find.byType(TextField), 'parcel');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    expect(find.text('Results for "parcel"'), findsOneWidget);
    expect(find.text('Your parcel'), findsOneWidget);
    expect(find.text('Lunch?'), findsNothing);
  });
}
