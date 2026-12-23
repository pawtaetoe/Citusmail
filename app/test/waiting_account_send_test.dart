// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// An account that came by sync and waits for its sign-in here can't send.

import 'package:citusmail/src/core/theme/citusmail_theme.dart';
import 'package:citusmail/src/core/widgets/ui/ui.dart';
import 'package:citusmail/src/features/accounts/state/reconnect.dart';
import 'package:citusmail/src/features/accounts/ui/reconnect_dialog.dart';
import 'package:citusmail/src/features/compose/state/compose_controller.dart';
import 'package:citusmail/src/features/compose/state/compose_starter.dart';
import 'package:citusmail/src/features/compose/state/outbox_controller.dart';
import 'package:citusmail/src/features/compose/ui/compose_page.dart';
import 'package:citusmail/src/features/compose/ui/send_button.dart';
import 'package:citusmail/src/features/inbox/state/mail_controller.dart';
import 'package:citusmail/src/features/inbox/ui/mail_shell.dart';
import 'package:citusmail/src/features/inbox/ui/outbox_tile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_compose/mail_compose.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_setup/mail_setup.dart';
import 'package:mail_store/mail_store.dart';

import 'support/controllers.dart';
import 'support/settle.dart';
import 'support/test_app.dart';

void main() {
  late TestApp app;
  late Account alice;
  late Account bob;
  setUp(() async {
    app = await TestApp.create();
    alice = app.store.accounts.all().single;
    bob = app.store.accounts.addFromSync(
      NewAccount(
        email: 'bob@x.example',
        username: 'bob@x.example',
        imap: alice.imap,
        smtp: alice.smtp,
      ),
      createdAt: DateTime.utc(2026, 11, 2),
    );
  });
  tearDown(() => app.dispose());

  ComposeController composeFrom(Account account) {
    final c = ComposeController(
      app.services,
      Draft(
        accountId: account.id,
        to: const [MailAddress(localPart: 'carol', domain: 'x.example')],
        subject: 'Plans',
        body: 'Sunday?',
      ),
    );
    addTearDown(c.dispose);
    return c;
  }

  Finder sendButton() => find
      .descendant(
        of: find.byType(SendButton),
        matching: find.byType(CitusButton),
      )
      .first;

  /// Queued before sending from such an account was stopped.
  OutboxEntry queueFromBob({SendSchedule? schedule, DateTime? notBefore}) =>
      app.store.outbox.enqueue(
        bob.id,
        SendAction(
          from: bob.email,
          recipients: const ['carol@x.example'],
          schedule: schedule,
        ),
        data: const OutgoingMessages()
            .forSending(composeFrom(alice).draft, alice)
            .bytes,
        notBefore: notBefore,
      );

  test('is not offered to send from', () {
    expect(composeFrom(alice).accounts.map((a) => a.id), [alice.id]);
    // The one a draft is already from stays in the menu.
    expect(composeFrom(bob).accounts.map((a) => a.id), [alice.id, bob.id]);
  });

  test('is not the account a new message starts from', () {
    final drafts = <Draft>[];
    final starter = ComposeStarter(
      app.services,
      accountInView: () => bob.id,
      notify: (_, {undo}) {},
    )..onCompose = drafts.add;
    addTearDown(starter.dispose);
    starter.compose();
    expect(drafts.single.accountId, alice.id);
  });

  test('Send stops until it is signed in', () {
    final c = composeFrom(bob);
    expect(c.readyToSend(), isFalse);
    expect(c.send(), isNull);
    expect(c.problems, {ComposeProblem.accountNeedsSignIn});
    expect(app.store.outbox.sends(), isEmpty);

    app.store.accounts.markSignedIn(bob.id);
    expect(c.send(), isA<ComposeSent>());
  });

  testWidgets('the compose window says to sign in', (tester) async {
    final c = ComposeController(app.services, composeFrom(bob).draft);
    addTearDown(c.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: CitusmailTheme.light(),
        home: Scaffold(body: ComposePage(controller: c)),
      ),
    );
    c.readyToSend();
    await tester.pump(const Duration(seconds: 1));
    expect(
      find.text(
        'Sign in to bob@x.example on this device before sending from it.',
      ),
      findsOneWidget,
    );
  });

  for (final (name, size, scale) in [
    ('phone', const Size(360, 640), 1.0),
    ('phone, large text', const Size(320, 640), 2.0),
    ('wide window', const Size(1400, 900), 1.0),
  ]) {
    testWidgets('Sign in beside the problem, then Send works ($name)', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final c = composeFrom(bob);
      final asked = <Account>[];
      var signsIn = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: CitusmailTheme.light(),
          home: MediaQuery(
            data: MediaQueryData(
              size: size,
              textScaler: TextScaler.linear(scale),
            ),
            child: ComposePage(
              controller: c,
              onSignIn: (account) async {
                asked.add(account);
                if (signsIn) app.store.accounts.markSignedIn(account.id);
              },
            ),
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      final signIn = find.byKey(const ValueKey('compose-sign-in'));
      expect(signIn, findsNothing);
      await tester.tap(sendButton());
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(signIn.hitTestable(), findsOneWidget);

      // Cancelled: nothing changes.
      await tester.tap(signIn);
      await tester.pump();
      expect(asked.single.id, bob.id);
      expect(c.problems, {ComposeProblem.accountNeedsSignIn});

      signsIn = true;
      await tester.tap(signIn);
      await tester.pump();
      expect(signIn, findsNothing);
      expect(c.problems, isEmpty);
      expect(c.draft.body, 'Sunday?');
      expect(app.store.outbox.sends(), isEmpty, reason: 'not sent by itself');
      expect(c.send(), isA<ComposeSent>());
    });
  }

  testWidgets('no Sign in for other problems', (tester) async {
    final c = ComposeController(app.services, Draft(accountId: alice.id));
    addTearDown(c.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: CitusmailTheme.light(),
        home: ComposePage(controller: c, onSignIn: (_) async {}),
      ),
    );
    c.readyToSend();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Add at least one recipient.'), findsOneWidget);
    expect(find.byKey(const ValueKey('compose-sign-in')), findsNothing);
  });

  testWidgets('Sign in opens the app\'s own sign-in over the message', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    app.store.accounts.remove(alice.id); // Bob's is the only one left.
    await tester.pumpWidget(
      MaterialApp(
        theme: CitusmailTheme.light(),
        home: MailShell(
          notifications: false,
          services: app.services,
          onAddAccount: () {},
          onAccountsChanged: () {},
          reconnector: Reconnector(
            verify: (settings, password) async =>
                const VerificationResult.success(),
            verifyOAuth: (settings, token) async =>
                const VerificationResult.success(),
            oauthSignIn: (provider, email) async => throw StateError('no'),
            readSecret: (key) async => null,
            save: (account, secret) async =>
                app.store.accounts.markSignedIn(account.id),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byTooltip('New message (C)'));
    await settleMail(tester);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.enterText(
      find.widgetWithText(TextField, 'Write your message'),
      'Sunday?',
    );
    await tester.tap(sendButton());
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('compose-sign-in')));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(ReconnectDialog), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Password'), 'pw');
    await tester.tap(find.text('Save'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    expect(find.byType(ReconnectDialog), findsNothing);
    expect(find.byKey(const ValueKey('compose-sign-in')), findsNothing);
    expect(find.text('Sunday?'), findsOneWidget);
    // What else stops it still shows.
    expect(find.text('Add at least one recipient.'), findsOneWidget);
    expect(app.store.outbox.sends(), isEmpty);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('the Outbox says what a queued message waits for', (
    tester,
  ) async {
    final entry = queueFromBob();
    final controller = MailController(app.services);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: CitusmailTheme.light(),
        home: Scaffold(
          body: OutboxTile(entry: entry, controller: controller),
        ),
      ),
    );
    expect(
      find.textContaining('Sign in to bob@x.example to send it.'),
      findsOneWidget,
    );
    expect(find.textContaining('Waiting to send'), findsNothing);
  });

  test('a scheduled message stays put until the sign-in', () {
    final c = Controllers(app);
    addTearDown(c.dispose);
    final outbox = OutboxController(
      app.services,
      c.followUps,
      c.compose,
      refresh: () {},
      notify: c.notify,
    );
    final at = DateTime.now().add(const Duration(days: 1));
    final entry = queueFromBob(
      schedule: SendSchedule(
        at: at,
        draft: composeFrom(bob).draft.encodeContent(),
      ),
      notBefore: at,
    );
    final scheduled = outbox.scheduledSends.all().single;
    outbox.sendScheduledNow(scheduled);
    expect(c.lastNotice, 'Sign in to bob@x.example to send it.');
    outbox.rescheduleSend(scheduled, at.add(const Duration(days: 1)), 'Moved');
    expect(c.lastNotice, 'Sign in to bob@x.example to send it.');
    expect(app.store.outbox.sends().single.id, entry.id);
  });
}
