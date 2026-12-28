// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Removing an account says which mail is lost with it: what was never
// sent, and drafts the server doesn't have.

import 'dart:typed_data';

import 'package:citusmail/src/core/theme/citusmail_theme.dart';
import 'package:citusmail/src/core/widgets/ui/ui.dart';
import 'package:citusmail/src/features/inbox/state/unsent_mail.dart';
import 'package:citusmail/src/features/inbox/ui/mail_shell.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_compose/mail_compose.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';

import 'support/test_app.dart';

void main() {
  late TestApp app;
  late MailStore store;
  late Account account;

  setUp(() async {
    app = await TestApp.create();
    store = app.store;
    account = store.accounts.all().single;
  });
  tearDown(() => app.dispose());

  Draft draft() => Draft(
    accountId: account.id,
    to: const [MailAddress(localPart: 'zoe', domain: 'x.example')],
    subject: 'Keys',
    body: 'Under the mat.',
  );

  String? lost() => UnsentMail.of(store, account.id).description;

  void schedule() =>
      Sender(store)
          .schedule(draft(), DateTime.now().add(const Duration(days: 1)));

  test('nothing to lose', () {
    store.outbox.enqueue(
      account.id,
      SetFlagsAction(
        mailboxId: store.mailboxes.inbox(account.id)!.id,
        uidValidity: 1,
        uids: const [1],
        add: const [r'\Seen'],
      ),
    );
    expect(lost(), isNull);
  });

  test('scheduled, waiting and failed emails are told apart', () {
    schedule();
    expect(lost(), '1 scheduled email');
    Sender(store).send(draft());
    Sender(store).send(draft());
    expect(lost(), '2 emails waiting to be sent and 1 scheduled email');
    store.outbox.markFailed(store.outbox.sends().last.id, 'refused');
    expect(
      lost(),
      '1 email waiting to be sent, 1 email that couldn\'t be sent '
      'and 1 scheduled email',
    );
  });

  test('an email that went out, without its copy in Sent, is not lost', () {
    Sender(store).send(draft());
    final entry = store.outbox.sends().single;
    store.outbox.updateAction(
      entry.id,
      (entry.action as SendAction).markAccepted(),
    );
    expect(lost(), isNull);
    store.outbox.markFailed(entry.id, 'no Sent folder');
    expect(lost(), isNull);
  });

  test('drafts on the device, and those not uploaded yet', () {
    final drafts = DraftStore(store)..save(draft());
    expect(lost(), '1 draft');
    expect(drafts.close(draft()), DraftOutcome.savedToServer);
    expect(lost(), '2 drafts');
    // Not a draft: a copy for another folder.
    store.outbox.enqueue(
      account.id,
      AppendAction(
        mailboxId: store.mailboxes.inbox(account.id)!.id,
        flags: const [r'\Seen'],
      ),
      data: Uint8List.fromList([65]),
    );
    expect(lost(), '2 drafts');
  });

  test('only of the account asked about', () {
    schedule();
    final other = store.accounts.add(
      NewAccount(
        email: 'bob@citusmail.test',
        username: 'bob',
        imap: account.imap,
        smtp: account.smtp,
      ),
    );
    expect(UnsentMail.of(store, other.id).description, isNull);
  });

  group('the dialog', () {
    Future<void> remove(WidgetTester tester) async {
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
      await tester.tap(find.byTooltip(RegExp('^Options for ')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove account'));
      await tester.pumpAndSettle();
    }

    testWidgets('names what is lost', (tester) async {
      schedule();
      await remove(tester);
      expect(
        tester
            .widget<CitusButton>(find.widgetWithText(CitusButton, 'Remove'))
            .variant,
        CitusButtonVariant.destructive,
      );
      expect(
        find.textContaining(
          'Only on this device, and will be lost: 1 scheduled email.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('is as before when nothing is', (tester) async {
      await remove(tester);
      expect(
        find.textContaining('Nothing is deleted on the server.'),
        findsOneWidget,
      );
      expect(find.textContaining('will be lost'), findsNothing);
    });
  });
}
