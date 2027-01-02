// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:citusmail/src/core/theme/app_icons.dart';
import 'package:citusmail/src/core/theme/citusmail_theme.dart';
import 'package:citusmail/src/core/widgets/avatar.dart';
import 'package:citusmail/src/features/inbox/state/mail_controller.dart';
import 'package:citusmail/src/features/inbox/state/mail_location.dart';
import 'package:citusmail/src/features/inbox/state/message_list_model.dart';
import 'package:citusmail/src/features/inbox/ui/inbox_heading.dart';
import 'package:citusmail/src/features/inbox/ui/mail_shell.dart';
import 'package:citusmail/src/features/inbox/ui/message_list_pane.dart';
import 'package:citusmail/src/features/inbox/ui/message_tile.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';

import 'support/app_fonts.dart';
import 'support/test_app.dart';

MailAddress _address(String address, [String? name]) => MailAddress(
  displayName: name,
  localPart: address.split('@').first,
  domain: address.split('@').last,
);

final _me = _address('alice@citusmail.test', 'Alice Example');
final _priya = _address('priya@studio.example', 'Priya Raman');
final _sam = _address('sam@x.example', 'Sam');

void main() {
  late TestApp app;

  setUpAll(loadAppFonts);
  setUp(() async => app = await TestApp.create());
  tearDown(() => app.dispose());

  StoredMailbox box(String name, [AccountId? account]) => app.store.mailboxes
      .forAccount(account ?? app.store.accounts.all().first.id)
      .firstWhere((b) => b.encodedName == name);

  StoredMessage add(
    String folder, {
    required int uid,
    required String subject,
    MailAddress? from,
    List<MailAddress> to = const [],
    List<MailAddress> cc = const [],
    List<MailAddress> bcc = const [],
    String? messageId,
    String? snippet,
    MessageCategory category = MessageCategory.general,
    Set<String> flags = const {r'\Seen'},
    DateTime? at,
    AccountId? account,
  }) {
    final mailbox = box(folder, account);
    app.store.messages.upsertSummaries(mailbox.id, [
      MessageSummary(
        uid: uid,
        receivedAt: at ?? DateTime.utc(2026, 10, 21, 8, uid % 60),
        subject: subject,
        from: from ?? _me,
        to: to,
        cc: cc,
        bcc: bcc,
        messageId: messageId,
        snippet: snippet,
        category: category,
        flags: MessageFlags.fromImap(flags.toList()),
      ),
    ]);
    return app.store.messages.byUid(mailbox.id, uid)!;
  }

  Future<void> settle(WidgetTester tester) async {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 400)),
    );
    await tester.pumpAndSettle();
  }

  Future<MailController> show(
    WidgetTester tester, {
    Size size = const Size(1400, 900),
    TargetPlatform platform = TargetPlatform.linux,
    bool dark = false,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final theme = dark
        ? CitusmailTheme.dark(platform: platform)
        : CitusmailTheme.light(platform: platform);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: MailShell(
          notifications: false,
          services: app.services,
          onAddAccount: () {},
          onAccountsChanged: () {},
        ),
      ),
    );
    await settle(tester);
    return tester
        .widget<MessageListPane>(find.byType(MessageListPane).first)
        .controller;
  }

  Future<void> goTo(
    WidgetTester tester,
    MailController controller,
    MailLocation location,
  ) async {
    controller.goTo(location);
    await settle(tester);
  }

  Future<void> openFolder(
    WidgetTester tester,
    MailController controller,
    String name, [
    AccountId? account,
  ]) {
    final mailbox = box(name, account);
    return goTo(
      tester,
      controller,
      FolderLocation(mailbox.id, mailbox.accountId),
    );
  }

  Finder tileOf(String subject) =>
      find.ancestor(of: find.text(subject), matching: find.byType(MessageTile));

  Finder inTile(String subject, Finder matching) =>
      find.descendant(of: tileOf(subject), matching: matching);

  String labelOf(WidgetTester tester, Pattern start) => tester
      .getSemantics(find.bySemanticsLabel(start))
      .getSemanticsData()
      .label;

  group('mail the user sent', () {
    testWidgets('a Sent row names who it went to, not the user', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      add(
        'Sent',
        uid: 10,
        subject: 'Budget',
        to: [_priya],
        cc: [_sam],
        bcc: [_address('bo@x.example')],
      );
      add('Sent', uid: 11, subject: 'Note to self', to: [_me]);
      add('Sent', uid: 12, subject: 'Hidden copy', bcc: [_sam]);
      final controller = await show(tester);
      await openFolder(tester, controller, 'Sent');

      expect(inTile('Budget', find.text('To: Priya Raman')), findsOneWidget);
      expect(inTile('Budget', find.text(' +2')), findsOneWidget);
      expect(inTile('Budget', find.text('Alice Example')), findsNothing);
      expect(
        tester.widget<Avatar>(inTile('Budget', find.byType(Avatar))).address,
        'priya@studio.example',
      );
      expect(
        labelOf(tester, RegExp(r'^To Priya Raman and 2 others\. Budget\.')),
        isNot(contains('From')),
      );
      expect(
        find.bySemanticsLabel('Select message to Priya Raman'),
        findsOneWidget,
      );
      expect(
        inTile('Note to self', find.text('To: Alice Example')),
        findsOneWidget,
      );
      expect(inTile('Hidden copy', find.text('To: Sam')), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('a draft with no recipient says so', (tester) async {
      final semantics = tester.ensureSemantics();
      add('Drafts', uid: 1, subject: 'Unfinished');
      final controller = await show(tester);
      await openFolder(tester, controller, 'Drafts');

      expect(inTile('Unfinished', find.text('(no recipient)')), findsOneWidget);
      expect(
        find.bySemanticsLabel(RegExp(r'^No recipient\. Unfinished\.')),
        findsOneWidget,
      );
      semantics.dispose();
    });

    testWidgets('outside Sent, only mail from that account names recipients', (
      tester,
    ) async {
      final work = app.store.accounts.add(
        NewAccount(
          email: 'alice@work.example',
          username: 'alice@work.example',
          imap: ServerSettings(
            host: 'mail.work.example',
            port: 993,
            security: ConnectionSecurity.implicitTls,
          ),
          smtp: ServerSettings(
            host: 'mail.work.example',
            port: 465,
            security: ConnectionSecurity.implicitTls,
          ),
        ),
      );
      app.store.mailboxes.replaceAll(work.id, [
        ImapMailboxInfo(
          encodedName: 'Archive',
          delimiter: '/',
          attributes: const {r'\Archive'},
        ),
      ]);
      add('Archive', uid: 1, subject: 'Filed reply', to: [_priya]);
      // From one of the user's accounts to another: received mail there.
      add(
        'Archive',
        uid: 2,
        subject: 'Forwarded home',
        to: [_address('alice@work.example')],
        account: work.id,
      );
      add('Junk', uid: 1, subject: 'Spoofed', to: [_me]);
      add('INBOX', uid: 30, subject: 'Reminder to myself', to: [_me]);
      final controller = await show(tester);

      expect(
        inTile('Reminder to myself', find.text('Alice Example')),
        findsOneWidget,
      );
      expect(inTile('Lunch?', find.text('Carol')), findsOneWidget);
      await openFolder(tester, controller, 'Archive');
      expect(
        inTile('Filed reply', find.text('To: Priya Raman')),
        findsOneWidget,
      );
      await openFolder(tester, controller, 'Archive', work.id);
      expect(
        inTile('Forwarded home', find.text('Alice Example')),
        findsOneWidget,
      );
      await openFolder(tester, controller, 'Junk');
      expect(inTile('Spoofed', find.text('Alice Example')), findsOneWidget);
    });

    testWidgets('pins and search results across folders follow the rule', (
      tester,
    ) async {
      add(
        'Sent',
        uid: 10,
        subject: 'Pinned quote',
        to: [_priya],
        flags: const {r'\Seen', r'\Flagged'},
      );
      final controller = await show(tester);

      await goTo(tester, controller, const PinsLocation());
      expect(
        inTile('Pinned quote', find.text('To: Priya Raman')),
        findsOneWidget,
      );
      expect(inTile('Keep this', find.text('Dave')), findsOneWidget);
      await goTo(tester, controller, const SearchLocation('quote'));
      expect(
        inTile('Pinned quote', find.text('To: Priya Raman')),
        findsOneWidget,
      );
    });

    test('pages loaded later name their recipients too', () {
      for (var i = 0; i < MessageListModel.flatPage + 5; i++) {
        add(
          'Sent',
          uid: 100 + i,
          subject: 'Mail $i',
          to: [_priya],
          at: DateTime.utc(2026, 5, 1, 0, i),
        );
      }
      final sent = box('Sent');
      final list = MessageListModel(app.store)
        ..show(FolderLocation(sent.id, sent.accountId));
      addTearDown(list.dispose);
      expect(list.loadMoreStored(), isTrue);

      expect(list.messages.length, greaterThan(MessageListModel.flatPage));
      expect(list.messages.every((m) => list.sentTo.containsKey(m.id)), isTrue);
    });

    testWidgets(
      'a long recipient keeps "+N" whole at any width and text size',
      (tester) async {
        add(
          'Sent',
          uid: 10,
          subject: 'Budget',
          to: [
            _address(
              'eleonore@club.example',
              'Éléonore Ångström-Ñúñez of the Very Long Committee for Affairs',
            ),
            for (var i = 0; i < 12; i++) _address('p$i@x.example'),
          ],
        );
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final controller = await show(tester);
        await openFolder(tester, controller, 'Sent');

        for (final scale in [1.0, 1.25, 1.5, 1.75, 2.0]) {
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          for (var width = 320.0; width <= 2560; width += 80) {
            final at = 'width $width, text $scale';
            tester.view.physicalSize = Size(width, 900);
            await tester.pumpAndSettle();

            expect(tester.takeException(), isNull, reason: at);
            final more = inTile('Budget', find.text(' +12'));
            final text = tester.renderObject<RenderParagraph>(more);
            expect(
              text.getMaxIntrinsicWidth(double.infinity),
              lessThanOrEqualTo(text.size.width + 0.5),
              reason: at,
            );
            expect(
              tester.getRect(more).right,
              lessThanOrEqualTo(tester.getRect(tileOf('Budget')).right),
              reason: at,
            );
          }
        }
      },
    );
  });

  testWidgets('without a preview the two lines sit in the middle of the row', (
    tester,
  ) async {
    add('INBOX', uid: 30, subject: 'No preview', from: _sam);
    await show(tester);

    final row = tester.getRect(tileOf('No preview'));
    final above =
        tester.getRect(inTile('No preview', find.text('Sam'))).top - row.top;
    final below =
        row.bottom -
        tester.getRect(inTile('No preview', find.text('No preview'))).bottom;
    expect(below - above, lessThan(10));
    expect(row.height, tester.getSize(tileOf('Lunch?')).height);
  });

  testWidgets('the row menu moves to a folder', (tester) async {
    await show(tester);
    await tester.tap(find.text('Lunch?'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Move to folder…'));
    await tester.pumpAndSettle();

    expect(find.text('Move to'), findsOneWidget);
    expect(find.text('Projects'), findsWidgets);
  });

  group('screen readers', () {
    testWidgets('a row is read once, preview included', (tester) async {
      final semantics = tester.ensureSemantics();
      add(
        'INBOX',
        uid: 30,
        subject: 'Sign in',
        from: _address('no-reply@bank.example', 'Bank'),
        category: MessageCategory.codes,
      );
      await show(tester);

      final hello = labelOf(tester, RegExp(r'From Stranger Danger\.'));
      expect(hello, isNot(contains('\n')));
      expect(hello, endsWith('. Visible body text.'));
      expect(
        labelOf(tester, RegExp(r'^Pinned\. From Dave\.')),
        isNot(contains('\n')),
      );
      semantics.dispose();
    });

    testWidgets('the code line can still be copied', (tester) async {
      final semantics = tester.ensureSemantics();
      final inbox = box('INBOX');
      app.store.messages.upsertSummaries(inbox.id, [
        MessageSummary(
          uid: 31,
          receivedAt: DateTime.utc(2026, 10, 22),
          subject: 'Your code',
          from: _address('no-reply@bank.example', 'Bank'),
          category: MessageCategory.codes,
          code: '482913',
        ),
      ]);
      await show(tester);

      expect(
        find.semantics.byPredicate((node) => node.tooltip == 'Copy code'),
        findsOne,
      );
      semantics.dispose();
    });

    testWidgets('"mark all read" is its own button, not the fold button', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await show(tester);

      final markAll = find.semantics.byPredicate(
        (node) => node.tooltip == 'Mark all General as read',
      );
      expect(markAll, findsOne);
      expect(markAll.evaluate().single.label, isEmpty);
      semantics.dispose();
    });
  });

  for (final text in [1.0, 1.3, 1.6, 2.0]) {
    testWidgets('a Snoozed row fits from 320 to 2560 wide at '
        '${(text * 100).round()}% text', (tester) async {
      // Tomorrow, and the longest form: another year's date.
      final soon = add(
        'INBOX',
        uid: 42,
        subject: 'Soon',
        from: _sam,
        messageId: 'soon@x.example',
        flags: const {r'\Seen', r'\Flagged'},
      );
      final later = add(
        'INBOX',
        uid: 43,
        subject: 'Much later',
        from: _priya,
        messageId: 'much@x.example',
      );
      tester.platformDispatcher.textScaleFactorTestValue = text;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final controller = await show(tester);
      final now = DateTime.now();
      controller.snooze(
        [soon],
        DateTime(now.year, now.month, now.day + 1, 10),
        'Snoozed',
      );
      controller.snooze([later], DateTime(now.year + 2, 9, 23, 10), 'Snoozed');
      await goTo(tester, controller, const SnoozedLocation());

      for (final width in [
        for (var w = 320.0; w <= 2560; w += 40) w,
        719.0,
        720.0,
        1099.0,
        1100.0,
      ]) {
        tester.view.physicalSize = Size(width, 900);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '$width');
        for (final (subject, sender) in [
          ('Soon', 'Sam'),
          ('Much later', 'Priya Raman'),
        ]) {
          final why = '$sender at $width';
          final tile = tester.getRect(tileOf(subject));
          final time = inTile(subject, find.textContaining(RegExp(r'10:00')));
          final drawn = tester.getRect(time);
          expect(tile.expandToInclude(drawn), tile, reason: why);
          final line = tester.renderObject<RenderParagraph>(
            find.descendant(of: time, matching: find.byType(RichText)),
          );
          expect(line.didExceedMaxLines, isFalse, reason: why);
          // The sender keeps room to be told apart.
          final name = tester.renderObject<RenderParagraph>(
            find.descendant(
              of: inTile(subject, find.text(sender)),
              matching: find.byType(RichText),
            ),
          );
          expect(
            name.size.width >= name.getMaxIntrinsicWidth(double.infinity) ||
                name.size.width >= name.textScaler.scale(14) * 4,
            isTrue,
            reason: '$why: ${name.size.width}',
          );
        }
      }
    });
  }

  testWidgets('a pinned row drops its pin under Pinned', (tester) async {
    add(
      'INBOX',
      uid: 50,
      subject: 'Pinned mail',
      from: _sam,
      flags: const {r'\Seen', r'\Flagged'},
    );
    final controller = await show(tester);
    Finder pin() => inTile('Pinned mail', find.byIcon(AppIcons.pinOn));

    // The smart inbox's Pinned section, then the Pins list.
    expect(pin(), findsNothing);
    await goTo(tester, controller, const PinsLocation());
    expect(pin(), findsNothing);
    await openFolder(tester, controller, 'INBOX');
    expect(pin(), findsOneWidget);
  });

  testWidgets('a narrow row with large text stacks, stamp first', (
    tester,
  ) async {
    add(
      'INBOX',
      uid: 51,
      subject: 'Quarterly planning and the budget for next year',
      from: _priya,
      flags: const {},
    );
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final semantics = tester.ensureSemantics();
    final controller = await show(
      tester,
      size: const Size(320, 900),
      platform: TargetPlatform.android,
    );
    await openFolder(tester, controller, 'INBOX');
    expect(tester.takeException(), isNull);

    const subject = 'Quarterly planning and the budget for next year';
    final name = tester.getRect(inTile(subject, find.text('Priya Raman')));
    final stamp = tester.getRect(inTile(subject, find.byType(Avatar)));
    final unread = tester.getRect(inTile(subject, find.text('Unread')));
    expect(stamp.bottom, lessThanOrEqualTo(name.top));
    expect(unread.bottom, lessThanOrEqualTo(name.top));
    expect(tester.widget<Text>(find.text(subject)).maxLines, 2);
    // The stamp is still the way to select the row.
    expect(find.bySemanticsLabel('Select Priya Raman'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('a selected row shows the ticked stamp, not a checkbox', (
    tester,
  ) async {
    final controller = await show(
      tester,
      size: const Size(390, 844),
      platform: TargetPlatform.android,
    );
    await openFolder(tester, controller, 'INBOX');
    Avatar stamp() =>
        tester.widget<Avatar>(inTile('Lunch?', find.byType(Avatar)));
    expect(stamp().selected, isFalse);

    await tester.tap(inTile('Lunch?', find.byType(Avatar)));
    await tester.pumpAndSettle();

    expect(stamp().selected, isTrue);
    expect(find.byType(Checkbox), findsNothing);
  });

  testWidgets('a row time is at least 14 px', (tester) async {
    add(
      'INBOX',
      uid: 52,
      subject: 'Dated',
      from: _sam,
      at: DateTime.utc(2020, 1, 2),
    );
    final controller = await show(tester);
    await openFolder(tester, controller, 'INBOX');

    final time = tester.widget<Text>(
      inTile('Dated', find.textContaining('2020')),
    );
    expect(time.style!.fontSize, 14);
  });

  for (final dark in [false, true]) {
    final theme = dark ? 'dark' : 'light';

    testWidgets('snoozed time and badge reach 4.5:1 in $theme', (tester) async {
      final message = add(
        'INBOX',
        uid: 40,
        subject: 'Later',
        from: _sam,
        messageId: 'later@x.example',
      );
      final controller = await show(tester, dark: dark);
      controller.snooze(
        [message],
        DateTime.now().add(const Duration(days: 3)),
        'Snoozed',
      );
      await goTo(tester, controller, const SnoozedLocation());

      final context = tester.element(tileOf('Later'));
      final list = ListColors.of(context);
      final hover = Theme.of(context).hoverColor;
      // The time is the first line's last text.
      final time = tester
          .widgetList<Text>(inTile('Later', find.byType(Text)))
          .firstWhere(
            (t) =>
                t.data != 'Sam' &&
                t.data != 'Later' &&
                t.style?.fontWeight == FontWeight.w600 &&
                t.data!.length > 3,
          );
      final color = time.style!.color!;
      for (final under in [
        list.background,
        list.selected,
        Color.alphaBlend(hover, list.background),
      ]) {
        expect(_contrast(color, under), greaterThanOrEqualTo(4.5));
        // The "Snoozed" badge: the colour on a 14% wash of itself.
        expect(
          _contrast(
            color,
            Color.alphaBlend(color.withValues(alpha: 0.14), under),
          ),
          greaterThanOrEqualTo(4.5),
        );
      }
    });

    testWidgets('an unread date on a checked row reaches 4.5:1 in $theme', (
      tester,
    ) async {
      final message = add(
        'INBOX',
        uid: 41,
        subject: 'Fresh',
        from: _sam,
        flags: const {},
        at: DateTime.utc(2025, 3, 4, 12),
      );
      final controller = await show(tester, dark: dark);
      controller.toggleSelected(message);
      await tester.pumpAndSettle();

      final date = tester.widget<Text>(
        inTile('Fresh', find.textContaining('2025')),
      );
      final list = ListColors.of(tester.element(tileOf('Fresh')));
      expect(
        _contrast(date.style!.color!, list.checked),
        greaterThanOrEqualTo(4.5),
      );
    });

    testWidgets('a read row\'s preview and date reach 4.5:1, ticked and open, '
        'under the pointer in $theme', (tester) async {
      final message = add(
        'INBOX',
        uid: 43,
        subject: 'Seen',
        from: _sam,
        at: DateTime.utc(2025, 3, 4, 12),
        snippet: 'The plan for Monday',
      );
      final controller = await show(tester, dark: dark);
      await openFolder(tester, controller, 'INBOX');
      final context = tester.element(tileOf('Seen'));
      final list = ListColors.of(context);
      final hover = Theme.of(context).hoverColor;
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);

      Future<void> readable(Color row, String state) async {
        await mouse.moveTo(tester.getCenter(tileOf('Seen')));
        await tester.pumpAndSettle();
        final under = Color.alphaBlend(hover, row);
        for (final (part, finder) in [
          ('preview', find.text('The plan for Monday')),
          // Under the pointer the buttons take the date's place.
          if (controller.selecting) ('date', find.textContaining('2025')),
        ]) {
          expect(
            _contrast(
              tester.widget<Text>(inTile('Seen', finder)).style!.color!,
              under,
            ),
            greaterThanOrEqualTo(4.5),
            reason: '$part, $state',
          );
        }
      }

      controller.toggleSelected(message);
      await tester.pumpAndSettle();
      await readable(list.checked, 'ticked');
      controller.clearSelection();
      unawaited(controller.open(message));
      await settle(tester);
      await readable(list.selected, 'open');
    });

    testWidgets('a code reaches 4.5:1 on a plain, ticked and open row in '
        '$theme', (tester) async {
      app.store.messages.upsertSummaries(box('INBOX').id, [
        MessageSummary(
          uid: 42,
          receivedAt: DateTime.utc(2026, 10, 22),
          subject: 'Your code',
          from: _address('no-reply@bank.example', 'Bank'),
          category: MessageCategory.codes,
          code: '482913',
        ),
      ]);
      final message = app.store.messages.byUid(box('INBOX').id, 42)!;
      final controller = await show(tester, dark: dark);
      final context = tester.element(tileOf('Your code'));
      final list = ListColors.of(context);
      final hover = Theme.of(context).hoverColor;

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);

      Future<void> readable(Color row, String state) async {
        for (final (at, under, pointer) in [
          (Offset.zero, row, 'away'),
          (
            tester.getCenter(tileOf('Your code')),
            Color.alphaBlend(hover, row),
            'over it',
          ),
        ]) {
          await mouse.moveTo(at);
          await tester.pumpAndSettle();
          for (final part in ['Code ', '482913']) {
            final text = tester.widget<Text>(
              inTile('Your code', find.text(part)),
            );
            expect(
              _contrast(text.style!.color!, under),
              greaterThanOrEqualTo(4.5),
              reason: '"$part" $state, pointer $pointer',
            );
          }
        }
      }

      await readable(list.background, 'plain');
      controller.toggleSelected(message);
      await tester.pumpAndSettle();
      await readable(list.checked, 'ticked');
      controller.clearSelection();
      unawaited(controller.open(message));
      await settle(tester);
      await readable(list.selected, 'open');
    });
  }

  group('section headers', () {
    setUp(() {
      var uid = 100;
      for (final category in [
        MessageCategory.general,
        MessageCategory.notifications,
        MessageCategory.newsletters,
        MessageCategory.codes,
      ]) {
        for (var i = 0; i < 120; i++) {
          add(
            'INBOX',
            uid: uid++,
            subject: '${category.name} $i',
            from: _priya,
            category: category,
            flags: const {},
          );
        }
      }
    });

    for (final platform in [TargetPlatform.linux, TargetPlatform.android]) {
      testWidgets('names are whole at any width and text size on '
          '${platform.name}', (tester) async {
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await show(tester, platform: platform);

        for (final scale in [1.0, 1.25, 1.5, 1.75, 2.0]) {
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          for (var width = 320.0; width <= 2560; width += 40) {
            final at = 'width $width, text $scale';
            // Tall enough for several sections of stacked rows.
            tester.view.physicalSize = Size(width, 8000);
            await tester.pumpAndSettle();

            expect(tester.takeException(), isNull, reason: at);
            var seen = 0;
            for (final name in [
              'Pinned',
              'Verification',
              'General',
              'Notifications',
              'Newsletters',
            ]) {
              final header = find.descendant(
                of: find.byType(MessageListPane),
                matching: find.text(name),
              );
              for (final element in header.evaluate()) {
                final text = element.renderObject! as RenderParagraph;
                seen++;
                expect(text.didExceedMaxLines, isFalse, reason: '$name $at');
                // One line: the word is not broken either.
                expect(
                  text.getMaxIntrinsicWidth(double.infinity),
                  lessThanOrEqualTo(text.size.width + 0.5),
                  reason: '$name $at',
                );
              }
            }
            expect(seen, greaterThanOrEqualTo(4), reason: at);
          }
        }
      });
    }

    Finder nameOf(String name) => find.descendant(
      of: find.byType(MessageListPane),
      matching: find.text(name),
    );
    Finder headerOf(String name) =>
        find.ancestor(of: nameOf(name), matching: find.byType(InboxHeading));
    Finder inHeader(String name, Finder what) =>
        find.descendant(of: headerOf(name), matching: what);
    int unreadIn(MailController c, SmartSection section) =>
        c.list.sections.firstWhere((s) => s.section == section).count.unread;

    testWidgets('folded: a count and no "mark all read" button', (
      tester,
    ) async {
      final controller = await show(tester, size: const Size(1400, 4000));
      final button = inHeader(
        'Newsletters',
        find.byTooltip('Mark all Newsletters as read'),
      );
      bool open() => controller.list.sections
          .firstWhere((s) => s.section == SmartSection.newsletters)
          .expanded;
      if (open()) controller.list.toggleSection(SmartSection.newsletters);
      await tester.pumpAndSettle();
      // Those above, and the test inbox's own "Weekly deals".
      expect(inHeader('Newsletters', find.text('121 new')), findsOneWidget);
      expect(button, findsNothing);

      await tester.tap(nameOf('Newsletters'));
      await tester.pumpAndSettle();
      expect(open(), isTrue);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(unreadIn(controller, SmartSection.newsletters), 0);
      expect(button, findsNothing);
      expect(open(), isTrue);
    });

    testWidgets('a count past 999 is capped', (tester) async {
      final controller = await show(tester, size: const Size(1400, 4000));
      for (var i = 0; i < 999 - 121; i++) {
        add(
          'INBOX',
          uid: 5000 + i,
          subject: 'More $i',
          from: _priya,
          category: MessageCategory.newsletters,
          flags: const {},
        );
      }
      controller.refresh();
      await tester.pumpAndSettle();
      expect(inHeader('Newsletters', find.text('999 new')), findsOneWidget);

      add(
        'INBOX',
        uid: 6000,
        subject: 'One more',
        from: _priya,
        category: MessageCategory.newsletters,
        flags: const {},
      );
      controller.refresh();
      await tester.pumpAndSettle();
      expect(inHeader('Newsletters', find.text('999+ new')), findsOneWidget);
    });

    final ways = <String, Future<void> Function(WidgetTester)>{
      'press and hold': (tester) => tester.longPress(nameOf('Newsletters')),
      'right-click': (tester) =>
          tester.tap(nameOf('Newsletters'), buttons: kSecondaryButton),
      'the menu key': (tester) async {
        Focus.of(tester.element(headerOf('Newsletters'))).requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      },
    };
    for (final MapEntry(key: way, value: open) in ways.entries) {
      testWidgets('$way: the menu marks all as read, with Undo', (
        tester,
      ) async {
        final controller = await show(tester, size: const Size(1400, 4000));
        await open(tester);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Mark all 121 as read'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump(const Duration(milliseconds: 500));
        expect(unreadIn(controller, SmartSection.newsletters), 0);
        expect(unreadIn(controller, SmartSection.notifications), 121);

        await tester.tap(find.text('Undo'));
        await tester.pumpAndSettle();
        expect(unreadIn(controller, SmartSection.newsletters), 121);
      });
    }

    testWidgets('screen readers: one label, and "mark all" as an action', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final controller = await show(tester, size: const Size(1400, 4000));
      final label = RegExp('^Newsletters, 121 messages, 121 unread');
      final node = tester.getSemantics(find.bySemanticsLabel(label));
      final actions = node.getSemanticsData().customSemanticsActionIds!;
      expect(actions.map((id) => CustomSemanticsAction.getAction(id)?.label), [
        'Mark all as read',
      ]);
      tester.semantics.customAction(
        find.semantics.byLabel(label),
        const CustomSemanticsAction(label: 'Mark all as read'),
      );
      await tester.pumpAndSettle();
      expect(unreadIn(controller, SmartSection.newsletters), 0);
      semantics.dispose();
    });

    testWidgets('a header stays at the top while its mail scrolls', (
      tester,
    ) async {
      final controller = await show(tester, size: const Size(1400, 500));
      for (var i = 0; i < 3; i++) {
        controller.list.showMoreInSection(SmartSection.general);
      }
      await tester.pumpAndSettle();
      final scroll = find.descendant(
        of: find.byType(MessageListPane),
        matching: find.byType(CustomScrollView),
      );
      final header = find.descendant(
        of: scroll,
        matching: find.text('General'),
      );
      await tester.scrollUntilVisible(
        find.text('general 60'),
        300,
        scrollable: find.descendant(
          of: scroll,
          matching: find.byType(Scrollable),
        ),
      );
      await tester.pumpAndSettle();

      final top = tester.getTopLeft(scroll).dy;
      expect(tester.getTopLeft(header).dy - top, inInclusiveRange(0, 30));
    });
  });
}

// WCAG relative contrast of two opaque colours.
double _contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return (x > y ? x + 0.05 : y + 0.05) / (x > y ? y + 0.05 : x + 0.05);
}
