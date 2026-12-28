// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:citusmail/src/core/theme/citusmail_theme.dart';
import 'package:citusmail/src/core/widgets/ui/ui.dart';
import 'package:citusmail/src/features/compose/state/compose_controller.dart';
import 'package:citusmail/src/features/compose/ui/compose_page.dart';
import 'package:citusmail/src/features/compose/ui/recipient_field.dart';
import 'package:citusmail/src/features/inbox/ui/mail_shell.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_compose/mail_compose.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';

import 'support/settle.dart';
import 'support/test_app.dart';

void main() {
  late TestApp app;
  setUp(() async => app = await TestApp.create());
  tearDown(() => app.dispose());

  AccountId accountIdOf() => app.store.accounts.all().single.id;

  Future<void> show(WidgetTester tester) async {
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
  }

  Future<void> settle(WidgetTester tester) async {
    await settleMail(tester);
    // Long enough for the compose screen to slide in.
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 400));
  }

  Finder field(String hint) => find.widgetWithText(TextField, hint);

  /// The first address field of the compose window (not the search box
  /// behind it).
  Finder toField() => find
      .descendant(
        of: find.byType(ComposePage),
        matching: find.byType(TextField),
      )
      .first;

  testWidgets(
    'clicking a suggested address adds it',
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.linux,
    }),
    (tester) async {
      await show(tester);
      await tester.tap(find.byTooltip('New message (C)'));
      await settle(tester);
      await tester.enterText(toField(), 'car');
      await tester.pump(RecipientField.pause);
      await tester.pump();
      final suggestion = find.text('carol@x.example');
      expect(suggestion, findsOneWidget);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: tester.getCenter(suggestion));
      await mouse.down(tester.getCenter(suggestion));
      await tester.pump();
      // A touchpad click moves a little.
      await mouse.moveBy(const Offset(2, 1));
      await mouse.up();
      await settle(tester);
      expect(find.text('Not an email address'), findsNothing);
      expect(
        find.descendant(
          of: find.byType(CitusChip),
          matching: find.text('Carol <carol@x.example>'),
        ),
        findsOneWidget,
        reason: 'the picked address became a chip',
      );
      expect(tester.widget<TextField>(toField()).controller?.text, isEmpty);
      // Lets the draft's autosave run.
      await tester.pump(const Duration(seconds: 10));
    },
  );

  testWidgets('write and send a new message, then undo it', (tester) async {
    await show(tester);
    await tester.tap(find.byTooltip('New message (C)'));
    await tester.pumpAndSettle();
    // The screen's title (the sidebar also has a "New message" button).
    final window = find.descendant(
      of: find.byType(ComposePage),
      matching: find.text('New message'),
    );
    expect(window, findsOneWidget);

    // Typing an address and a comma makes a chip.
    await tester.enterText(toField(), 'Bob <bob@x.example>,');
    await tester.pump();
    expect(
      find.widgetWithText(CitusChip, 'Bob <bob@x.example>'),
      findsOneWidget,
    );
    await tester.enterText(field('Subject'), 'Plans');
    await tester.enterText(field('Write your message'), 'See you at 7.');
    await tester.tap(find.text('Send'));
    await tester.pump();

    expect(window, findsNothing, reason: 'window closed');
    expect(find.text('Sending…'), findsOneWidget);
    final queued = app.store.outbox.sends().single;
    expect(
      queued.notBefore.isAfter(DateTime.now()),
      isTrue,
      reason: 'undo window',
    );
    final sent = const MimeParser().parse(queued.data!);
    expect(sent.to.single.address, 'bob@x.example');
    expect(sent.subject, 'Plans');

    // Undo brings the message back into a compose window (once the notice
    // has slid in, as for a person).
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(app.store.outbox.sends(), isEmpty);
    expect(
      find.widgetWithText(CitusChip, 'Bob <bob@x.example>'),
      findsOneWidget,
    );
    final body = tester.widget<TextField>(field('Write your message'));
    expect(body.controller!.text, 'See you at 7.');
  });

  testWidgets('sending needs a recipient; a bad address is pointed out', (
    tester,
  ) async {
    await show(tester);
    await tester.tap(find.byTooltip('New message (C)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Send'));
    await tester.pump();
    expect(find.text('Add at least one recipient.'), findsOneWidget);

    await tester.enterText(toField(), 'not an address');
    await tester.tap(find.text('Send'));
    await tester.pump();
    expect(find.textContaining('Check the addresses'), findsOneWidget);
    expect(app.store.outbox.sends(), isEmpty);
    await tester.tap(find.byTooltip('Discard'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Discard'));
    await tester.pumpAndSettle();
  });

  testWidgets('closing keeps the draft in the Drafts folder', (tester) async {
    await show(tester);
    await tester.tap(find.byTooltip('New message (C)'));
    await tester.pumpAndSettle();
    await tester.enterText(field('Subject'), 'Unfinished');
    await tester.tap(find.byTooltip('Close (keeps the draft)'));
    await tester.pumpAndSettle();
    expect(find.text('Saved to Drafts.'), findsOneWidget);
    final queued = app.store.outbox.all(accountIdOf()).single;
    expect(queued.action, isA<AppendAction>());
    expect(const MimeParser().parse(queued.data!).subject, 'Unfinished');
  });

  testWidgets('an empty new message is just dropped', (tester) async {
    await show(tester);
    await tester.tap(find.byTooltip('New message (C)'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Close (keeps the draft)'));
    await tester.pumpAndSettle();
    expect(find.text('Saved to Drafts.'), findsNothing);
    expect(app.store.outbox.all(accountIdOf()), isEmpty);
  });

  group('keys while writing', () {
    Future<void> ctrlEnter(WidgetTester tester) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
    }

    testWidgets('Ctrl+Enter sends once, as Send does', (tester) async {
      await show(tester);
      await tester.tap(find.byTooltip('New message (C)'));
      await tester.pumpAndSettle();
      await tester.enterText(toField(), 'bob@x.example,');
      await tester.enterText(field('Subject'), 'Plans');
      await tester.enterText(field('Write your message'), 'See you at 7.');
      await ctrlEnter(tester);
      await ctrlEnter(tester);
      await tester.pumpAndSettle();

      expect(find.byType(ComposePage), findsNothing);
      expect(find.text('Sending…'), findsOneWidget);
      final sent = const MimeParser().parse(
        app.store.outbox.sends().single.data!,
      );
      expect(sent.subject, 'Plans');
    });

    testWidgets('Ctrl+Enter asks the same questions as Send', (tester) async {
      await show(tester);
      await tester.tap(find.byTooltip('New message (C)'));
      await tester.pumpAndSettle();
      await ctrlEnter(tester);
      expect(find.text('Add at least one recipient.'), findsOneWidget);

      await tester.enterText(toField(), 'bob@x.example,');
      await ctrlEnter(tester);
      await tester.pumpAndSettle();
      expect(find.text('Send without a subject?'), findsOneWidget);
      await ctrlEnter(tester);
      await tester.pumpAndSettle();
      expect(
        find.text('Send without a subject?'),
        findsOneWidget,
        reason: 'keys do not reach the window under the question',
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.byType(ComposePage), findsOneWidget);
      expect(app.store.outbox.sends(), isEmpty);
      await tester.tap(find.byTooltip('Discard'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Discard'));
      await tester.pumpAndSettle();
    });

    testWidgets('Esc closes open suggestions first, then the window', (
      tester,
    ) async {
      await show(tester);
      await tester.tap(find.byTooltip('New message (C)'));
      await settle(tester);
      await tester.enterText(field('Subject'), 'Unfinished');
      await tester.tap(toField());
      await tester.enterText(toField(), 'car');
      await tester.pump(RecipientField.pause);
      await tester.pump();
      expect(find.text('carol@x.example'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('carol@x.example'), findsNothing);
      expect(find.byType(ComposePage), findsOneWidget);

      // "car" is no address: it asks before leaving it out.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.byType(ComposePage), findsNothing);
      expect(find.text('Saved to Drafts.'), findsOneWidget);
      final queued = app.store.outbox.all(accountIdOf()).single;
      expect(queued.action, isA<AppendAction>());
      expect(const MimeParser().parse(queued.data!).subject, 'Unfinished');
    });
  });

  testWidgets('reply from the reader quotes and addresses the sender', (
    tester,
  ) async {
    await show(tester);
    await tester.tap(find.text('Hello there'));
    await settle(tester);
    await tester.tap(find.widgetWithText(CitusButton, 'Reply'));
    await tester.pumpAndSettle();
    expect(
      find.widgetWithText(CitusChip, 'Stranger Danger <stranger@x.example>'),
      findsOneWidget,
    );
    expect(find.text('Re: Hello there'), findsWidgets);
    // The reply is written above the quote.
    final body = tester.widget<TextField>(field('Write your message'));
    expect(body.controller!.text, isEmpty);
    final quote = tester.widget<TextField>(
      find.byKey(const ValueKey('compose-quote')),
    );
    expect(quote.controller!.text, contains('wrote:'));
    expect(quote.controller!.text, contains('> Visible'));
  });

  testWidgets('a draft in the Drafts folder opens for editing', (tester) async {
    final drafts = app.store.mailboxes.bySpecialUse(
      accountIdOf(),
      SpecialUse.drafts,
    )!;
    final built = const OutgoingMessages().forDraftsFolder(
      Draft(
        accountId: accountIdOf(),
        to: const [MailAddress(localPart: 'carol', domain: 'x.example')],
        subject: 'Half done',
        body: 'Started this earlier',
      ),
      app.store.accounts.byId(accountIdOf())!,
    );
    app.store.messages.upsertSummaries(drafts.id, [
      MessageSummary(
        uid: 1,
        receivedAt: DateTime.utc(2026),
        subject: 'Half done',
        messageId: built.messageId,
        flags: MessageFlags.fromImap([r'\Draft', r'\Seen']),
      ),
    ]);
    final stored = app.store.messages.byUid(drafts.id, 1)!;
    app.store.messages.saveBody(stored.id, built.bytes, searchableText: '');

    await show(tester);
    await tester.tap(find.text('Drafts'));
    await tester.pump();
    await tester.tap(find.text('Half done'));
    await settle(tester);
    final body = tester.widget<TextField>(field('Write your message'));
    expect(body.controller!.text.trim(), 'Started this earlier');
    expect(find.widgetWithText(CitusChip, 'carol@x.example'), findsOneWidget);
  });

  testWidgets('a failed send shows in the Outbox with Try again', (
    tester,
  ) async {
    final entry = app.store.outbox.enqueue(
      accountIdOf(),
      SendAction(from: 'alice@citusmail.test', recipients: ['bob@x.example']),
      data: MessageBuilder()
          .build(
            OutgoingMessage(
              from: const MailAddress(
                localPart: 'alice',
                domain: 'citusmail.test',
              ),
              to: const [MailAddress(localPart: 'bob', domain: 'x.example')],
              subject: 'Refused one',
              textBody: 'x',
            ),
          )
          .bytes,
    );
    app.store.outbox.markFailed(entry.id, '550 mailbox unavailable');
    await show(tester);
    await tester.tap(find.text('Outbox'));
    await tester.pump();
    expect(find.text('Refused one'), findsOneWidget);
    expect(find.textContaining('550 mailbox unavailable'), findsOneWidget);
    await tester.tap(find.byTooltip('Try again'));
    await tester.pump();
    expect(app.store.outbox.byId(entry.id)!.state, OutboxState.pending);
  });

  group('a reply or forward closed without writing', () {
    const bob = MailAddress(localPart: 'bob', domain: 'x.example');
    Draft reply() => Draft(
      accountId: accountIdOf(),
      to: const [bob],
      subject: 'Re: Plans',
      quote: 'On Mon, Bob wrote:\n> Plans?',
      inReplyTo: 'plans@x.example',
    );

    test('is not kept in Drafts', () {
      final c = ComposeController(app.services, reply());
      addTearDown(c.dispose);
      expect(c.close(), isA<ComposeClosed>());
      expect(app.store.outbox.all(accountIdOf()), isEmpty);
      expect(app.store.drafts.all(), isEmpty);
    });

    test('is kept once something was written', () {
      final c = ComposeController(app.services, reply());
      addTearDown(c.dispose);
      c.setBody('Sounds good');
      c.close();
      expect(
        app.store.outbox.all(accountIdOf()).single.action,
        isA<AppendAction>(),
      );
    });
  });

  group('a draft sent or kept from another account', () {
    late Account alice;
    late Account work;
    late StoredMailbox aliceDrafts;
    late StoredMailbox workDrafts;

    setUp(() {
      alice = app.store.accounts.all().single;
      aliceDrafts = app.store.mailboxes.bySpecialUse(
        alice.id,
        SpecialUse.drafts,
      )!;
      work = app.store.accounts.add(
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
      workDrafts = app.store.mailboxes.replaceAll(work.id, [
        ImapMailboxInfo(
          encodedName: 'Drafts',
          delimiter: '/',
          attributes: const {r'\Drafts'},
        ),
      ]).single;
    });

    /// A draft opened from Alice's Drafts folder, then sent from work.
    ComposeController fromAliceToWork({DraftCopy? copy}) {
      final c = ComposeController(
        app.services,
        Draft(
          accountId: alice.id,
          to: const [MailAddress(localPart: 'bob', domain: 'x.example')],
          subject: 'Plans',
          body: 'See you there.',
          savedMessageId: copy == null ? 'older-copy@citusmail.test' : '',
          savedCopy: copy,
        ),
      );
      addTearDown(c.dispose);
      c.setAccount(work.id);
      return c;
    }

    /// Where the older copy is removed from.
    List<MailboxId> removedFrom() => [
      for (final account in [alice, work])
        for (final e in app.store.outbox.all(account.id))
          if (e.action
              case RemoveDraftAction(:final mailboxId, :final messageId)
              when messageId == 'older-copy@citusmail.test')
            mailboxId,
    ];

    test('sent: the older copy leaves the first account\'s Drafts', () {
      expect(fromAliceToWork().send(), isA<ComposeSent>());
      expect(removedFrom(), [aliceDrafts.id]);
      expect(removedFrom(), isNot(contains(workDrafts.id)));
    });

    test('a copy without a Message-ID leaves too, once the draft is on the '
        'device', () {
      app.store.mailboxes.saveSyncState(
        aliceDrafts.id,
        const MailboxSyncState(uidValidity: 7),
      );
      final c = fromAliceToWork(
        copy: DraftCopy(mailboxId: aliceDrafts.id, uidValidity: 7, uid: 9),
      );
      expect(app.store.drafts.all().single.accountId, work.id);
      final removed = app.store.outbox.all(alice.id).single.action;
      expect((removed as DeleteAction).mailboxId, aliceDrafts.id);
      expect(removed.uids, [9]);
      c.close();
      final kept = app.store.outbox.all(work.id).single.action;
      expect((kept as AppendAction).replaces, isNull);
    });

    test('kept: the older copy leaves the first account\'s Drafts', () {
      fromAliceToWork().close();
      expect(removedFrom(), [aliceDrafts.id]);
    });
  });
}
