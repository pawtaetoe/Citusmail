// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// The bar for selected mail and the keys that act on it: what they say
// about mail deleted for good, and how the bar fits its room.

import 'package:citusmail/src/core/theme/citusmail_theme.dart';
import 'package:citusmail/src/core/widgets/ui/ui.dart';
import 'package:citusmail/src/features/inbox/state/mail_controller.dart';
import 'package:citusmail/src/features/inbox/ui/mail_shell.dart';
import 'package:citusmail/src/features/inbox/ui/message_list_pane.dart';
import 'package:citusmail/src/features/inbox/ui/selection_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_ai/mail_ai.dart';
import 'package:mail_ai/testing.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';

import 'support/app_fonts.dart';
import 'support/second_account.dart';
import 'support/test_app.dart';

void main() {
  late TestApp app;

  setUpAll(loadAppFonts);
  setUp(
    () async =>
        app = await TestApp.create(aiProviders: (_) => FakeAiProvider()),
  );
  tearDown(() => app.dispose());

  StoredMessage message(String subject) => app.store.messages
      .list(const MessageQuery.inbox(limit: 500))
      .firstWhere((m) => m.subject == subject);

  Set<String?> inbox() => {
    for (final m in app.store.messages.list(const MessageQuery.inbox()))
      m.subject,
  };

  Future<MailController> show(
    WidgetTester tester, {
    Size size = const Size(1400, 900),
    TargetPlatform platform = TargetPlatform.linux,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: CitusmailTheme.light(platform: platform),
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
    return tester
        .widget<MessageListPane>(find.byType(MessageListPane).first)
        .controller;
  }

  Future<void> select(
    WidgetTester tester,
    MailController controller,
    List<StoredMessage> messages,
  ) async {
    messages.forEach(controller.toggleSelected);
    await tester.pump();
  }

  Finder inBar(Finder matching) =>
      find.descendant(of: find.byType(SelectionBar), matching: matching);

  testWidgets('"Not spam" is for Spam only, and moves all that is selected', (
    tester,
  ) async {
    final account = app.store.accounts.all().single;
    final junk = app.store.mailboxes
        .forAccount(account.id)
        .firstWhere((b) => b.specialUse == SpecialUse.junk);
    app.store.messages.upsertSummaries(junk.id, [
      for (final (i, subject) in ['Raffle', 'Invoice', 'Stays'].indexed)
        MessageSummary(
          uid: 70 + i,
          receivedAt: DateTime.utc(2026, 11, 6, 15, i),
          subject: subject,
          from: const MailAddress(localPart: 'me', domain: 'other.example'),
        ),
    ]);
    final controller = await show(tester);
    await select(tester, controller, [message('Lunch?')]);
    expect(inBar(find.byTooltip('Not spam')), findsNothing);
    controller.clearSelection();

    await tester.tap(find.text('Spam'));
    await tester.pumpAndSettle();
    await select(tester, controller, [
      for (final m in controller.list.visible)
        if (m.subject != 'Stays') m,
    ]);
    expect(inBar(find.byTooltip('Report spam')), findsNothing);
    await tester.tap(inBar(find.byTooltip('Not spam')));
    await tester.pump();
    expect(find.text('Not spam. Moved 2 to Inbox.'), findsOne);
    // Shown in the Inbox once the server has moved them.
    expect([for (final m in controller.list.visible) m.subject], ['Stays']);
    expect(controller.selecting, isFalse);
  });

  // Alice's account has no Trash folder; Bob's has one.
  group('delete', () {
    late List<StoredMessage> bobs;
    setUp(() {
      bobs = addSecondAccount(
        app.store,
        folders: {'Trash'},
        subjects: ['Choir', 'Tea', 'Bikes'],
      );
    });

    testWidgets('some for good: asks about those only; Undo restores all', (
      tester,
    ) async {
      final controller = await show(tester);
      final before = inbox();
      await select(tester, controller, [
        message('Lunch?'),
        message('Weekly deals'),
        ...bobs,
      ]);
      expect(inBar(find.byTooltip('Delete forever')), findsNothing);

      await tester.tap(inBar(find.byTooltip('Delete')));
      await tester.pumpAndSettle();
      expect(find.text('Delete 5 messages?'), findsOneWidget);
      expect(
        find.text(
          '2 of these 5 messages will be deleted from the server and can\'t '
          'be recovered. The other 3 go to Trash.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(inbox(), before);

      await tester.tap(inBar(find.byTooltip('Delete')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Moved 3 to Trash, deleted 2 forever'), findsOneWidget);
      expect(
        inbox().intersection({'Lunch?', 'Weekly deals', 'Choir'}),
        isEmpty,
      );

      controller.undoNotice!();
      await tester.pump();
      expect(inbox(), before);
    });

    testWidgets('one of two for good', (tester) async {
      final controller = await show(tester);
      await select(tester, controller, [message('Lunch?'), bobs.first]);
      await tester.tap(inBar(find.byTooltip('Delete')));
      await tester.pumpAndSettle();
      expect(
        find.text(
          '1 of these 2 messages will be deleted from the server and can\'t '
          'be recovered. The other one goes to Trash.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('all for good: asks about all', (tester) async {
      final controller = await show(tester);
      await select(tester, controller, [
        message('Lunch?'),
        message('Weekly deals'),
      ]);
      await tester.tap(inBar(find.byTooltip('Delete forever')));
      await tester.pumpAndSettle();
      expect(find.text('Delete forever?'), findsOneWidget);
      expect(find.textContaining('These 2 messages will be'), findsOneWidget);
    });

    testWidgets('all to Trash: doesn\'t ask', (tester) async {
      final controller = await show(tester);
      await select(tester, controller, bobs);
      await tester.tap(inBar(find.byTooltip('Move to Trash (#)')));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(Dialog), findsNothing);
      expect(find.text('Moved 3 to Trash'), findsOneWidget);
    });

    // The keys never delete for good: they say which button does.
    for (final (name, key, character) in [
      ('Delete', LogicalKeyboardKey.delete, null),
      ('#', LogicalKeyboardKey.digit3, '#'),
    ]) {
      testWidgets('$name on an open message: deletes nothing and says how', (
        tester,
      ) async {
        final controller = await show(tester);
        final before = inbox();
        await tester.runAsync(() => controller.open(message('Lunch?')));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.sendKeyEvent(key, character: character);
        await tester.pump(const Duration(milliseconds: 400));
        expect(
          find.text('To delete it forever, use the Delete forever button.'),
          findsOneWidget,
        );
        expect(find.byTooltip('Delete forever'), findsOneWidget);
        expect(find.byType(Dialog), findsNothing);
        expect(inbox(), before);
      });

      testWidgets('$name on a selection: deletes nothing and says how', (
        tester,
      ) async {
        final controller = await show(tester);
        final before = inbox();
        await select(tester, controller, [
          message('Lunch?'),
          message('Weekly deals'),
        ]);
        await tester.sendKeyEvent(key, character: character);
        await tester.pump(const Duration(milliseconds: 400));
        expect(
          find.text('To delete them forever, use the Delete forever button.'),
          findsOneWidget,
        );

        await select(tester, controller, bobs);
        await tester.sendKeyEvent(key, character: character);
        await tester.pumpAndSettle(const Duration(milliseconds: 400));
        expect(
          find.text(
            '2 of these 5 messages would be deleted forever. To delete them '
            'all, use the Delete button.',
          ),
          findsOneWidget,
        );
        expect(inbox(), before);
      });
    }

    testWidgets('Delete still moves to Trash where there is one', (
      tester,
    ) async {
      final controller = await show(tester);
      await select(tester, controller, bobs);
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Moved 3 to Trash'), findsOneWidget);
    });
  });

  testWidgets('E and Delete with no message open say nothing', (tester) async {
    await show(tester);
    final before = inbox();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyE);
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(SnackBar), findsNothing);
    expect(inbox(), before);
  });

  group('at any width and text size', () {
    const many = 1200;

    setUp(() {
      final inbox = app.store.mailboxes.inbox(
        app.store.accounts.all().single.id,
      )!;
      app.store.messages.upsertSummaries(inbox.id, [
        for (var i = 0; i < many; i++)
          MessageSummary(
            uid: 1000 + i,
            // Snoozable, so every action shows.
            messageId: 'note-$i@x.example',
            receivedAt: DateTime.utc(
              2026,
              10,
              19,
            ).subtract(Duration(minutes: i)),
            subject: 'Note $i',
            from: const MailAddress(localPart: 'erin', domain: 'x.example'),
          ),
      ]);
    });

    Future<void> tidyOn(WidgetTester tester) => tester.runAsync(() async {
      await app.services.ai.saveProvider(
        AiProviderKind.claude,
        key: 'test-key',
        model: 'fake-large',
      );
      app.services.ai.setOn(AiFeatures.actions.id, true);
    });

    for (final platform in [TargetPlatform.linux, TargetPlatform.android]) {
      testWidgets('the count is whole and every action in reach on '
          '${platform.name}', (tester) async {
        await tidyOn(tester);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final controller = await show(tester, platform: platform);
        controller.selection.value = {
          for (final m in _all(app.store))
            if (m.messageId != null) m.id,
        };

        for (final scale in [1.0, 1.25, 1.5, 1.75, 2.0]) {
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          for (var width = 320.0; width <= 2560; width += 40) {
            final at = 'width $width, text $scale';
            tester.view.physicalSize = Size(width, 900);
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 300));
            expect(tester.takeException(), isNull, reason: at);

            final label = find.text('$many selected');
            expect(label, findsOneWidget, reason: at);
            final count = tester.renderObject<RenderParagraph>(
              find.descendant(of: label, matching: find.byType(RichText)),
            );
            expect(count.didExceedMaxLines, isFalse, reason: at);
            expect(
              count.getMaxIntrinsicWidth(double.infinity),
              lessThanOrEqualTo(count.size.width + 0.5),
              reason: 'one line, $at',
            );

            // Every button is inside the bar, beside the others.
            final bar = tester.getRect(find.byType(SelectionBar));
            final buttons = [
              for (final e in inBar(find.byType(TextButton)).evaluate())
                tester.getRect(find.byWidget(e.widget)),
            ]..sort((a, b) => a.left.compareTo(b.left));
            for (final (i, button) in buttons.indexed) {
              expect(button.right, lessThanOrEqualTo(bar.right), reason: at);
              if (i > 0) {
                expect(
                  button.left,
                  greaterThanOrEqualTo(buttons[i - 1].right - 0.5),
                  reason: at,
                );
              }
            }
            // Each action once: a button, or a line under More.
            final phone = find
                .byType(MessageSelectionControls)
                .evaluate()
                .isNotEmpty;
            final reachable = [
              for (final e in inBar(find.byType(Tooltip)).evaluate())
                (e.widget as Tooltip).message,
              for (final e in inBar(find.byType(CitusMenuButton)).evaluate())
                for (final item in (e.widget as CitusMenuButton).items)
                  ((item as CitusMenuItem).child as Text).data,
            ]..remove('More');
            expect(
              reachable,
              unorderedEquals([
                'Cancel selection (Esc)',
                'Select all shown',
                'Archive (E)',
                'Delete forever',
                'Snooze (B)',
                'Mark as read (U)',
                'Pin (S)',
                'Move to folder (V)',
                'Report spam',
                // The phone's own header has it.
                if (!phone) 'Ask AI to tidy',
              ]),
              reason: at,
            );
          }
        }
      });
    }

    testWidgets('a narrow list with large text: tidy is under More', (
      tester,
    ) async {
      await tidyOn(tester);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final controller = await show(
        tester,
        size: const Size(720, 900),
        platform: TargetPlatform.android,
      );
      await select(tester, controller, [message('Note 1')]);
      expect(inBar(find.byTooltip('Ask AI to tidy')), findsNothing);
      await tester.tap(inBar(find.byTooltip('More')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ask AI to tidy'));
      await tester.pumpAndSettle();
      expect(find.text('Suggest'), findsOneWidget);
    });

    testWidgets('large text: what doesn\'t fit is under More, and works', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final controller = await show(tester, size: const Size(1100, 900));
      await select(tester, controller, [message('Note 1')]);
      expect(find.byTooltip('Pin (S)'), findsNothing);
      await tester.tap(inBar(find.byTooltip('More')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Pin (S)'));
      await tester.pump();
      expect(message('Note 1').flags.flagged, isTrue);
    });
  });
}

/// Every message in the inboxes.
List<StoredMessage> _all(MailStore store) {
  final all = <StoredMessage>[];
  var query = const MessageQuery.inbox(limit: 500);
  while (true) {
    final page = store.messages.list(query);
    all.addAll(page);
    if (page.length < 500) return all;
    query = query.after(page.last);
  }
}
