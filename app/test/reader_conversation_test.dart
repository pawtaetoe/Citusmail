// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:citusmail/src/core/theme/citusmail_theme.dart';
import 'package:citusmail/src/features/inbox/ui/mail_shell.dart';
import 'package:citusmail/src/features/inbox/ui/message_tile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';

import 'support/second_account.dart';
import 'support/test_app.dart';
import 'support/thread_mail.dart';

/// What the reader says about a message's place: its conversation, its
/// account, and where a scam belongs.
void main() {
  late TestApp app;
  late AccountId second;

  Future<void> show(WidgetTester tester, {bool several = true}) async {
    tester.view.physicalSize = const Size(1440, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    app = (await tester.runAsync(TestApp.create))!;
    addTearDown(() => tester.runAsync(app.dispose));
    second = several
        ? addSecondAccount(
                app.store,
                email: 'info@example.com',
                folders: {'Junk', 'Trash'},
                subjects: [],
              ).firstOrNull?.accountId ??
              app.store.accounts.all().last.id
        : app.store.accounts.all().single.id;
    addThreadMail(app.store, second);
    await tester.pumpWidget(
      MaterialApp(
        theme: CitusmailTheme.light(platform: TargetPlatform.linux),
        home: MailShell(
          notifications: false,
          services: app.services,
          onAddAccount: () {},
          onAccountsChanged: () {},
        ),
      ),
    );
    await _settle(tester);
  }

  Finder row(String subject) => find.byWidgetPredicate(
    (w) => w is MessageTile && w.message.subject == subject,
  );

  Future<void> open(WidgetTester tester, String subject) async {
    await tester.tap(row(subject));
    await _settle(tester);
  }

  testWidgets('an older message says how many are newer, and opens the '
      'newest', (tester) async {
    await show(tester);
    await open(tester, 'Site visit 2');
    expect(find.text('2 newer messages in this conversation'), findsOne);

    await tester.tap(find.text('Open the newest'));
    await _settle(tester);
    expect(find.textContaining('Answer 4', findRichText: true), findsWidgets);
    expect(find.textContaining('newer message'), findsNothing);
  });

  testWidgets('one newer message is said in the singular', (tester) async {
    await show(tester);
    await open(tester, 'Site visit 3');
    expect(find.text('1 newer message in this conversation'), findsOne);
  });

  testWidgets('the repeated message folds, and unfolds', (tester) async {
    await show(tester);
    await open(tester, 'Site visit 4');
    final quote = find.textContaining('visit the greenhouse on');
    expect(quote, findsNothing);
    expect(find.textContaining('Maya Lindqvist wrote:'), findsOne);

    await tester.tap(find.text('Show quoted text'));
    await tester.pump();
    expect(quote, findsOne);
    await tester.tap(find.text('Hide quoted text'));
    await tester.pump();
    expect(quote, findsNothing);
  });

  testWidgets('the header names the account, with several only', (
    tester,
  ) async {
    await show(tester);
    await open(tester, 'Site visit');
    expect(find.text('Account: info@example.com'), findsOne);
  });

  testWidgets('one account: neither row nor header names it', (tester) async {
    await show(tester, several: false);
    expect(tester.widget<MessageTile>(row('Site visit')).account, isNull);
    await open(tester, 'Site visit');
    expect(find.textContaining('Account: '), findsNothing);
  });

  testWidgets('rows name the account in the combined inbox', (tester) async {
    await show(tester);
    expect(
      find.descendant(of: row('Site visit'), matching: find.text('info')),
      findsOne,
    );
    expect(tester.widget<MessageTile>(row('Lunch?')).account, 'alice');
  });

  testWidgets('a scam warning moves the message to its Spam folder, with '
      'Undo', (tester) async {
    await show(tester);
    await open(tester, 'Your account is limited');
    final junk = app.store.mailboxes.bySpecialUse(second, SpecialUse.junk)!;
    await tester.tap(find.text('Move to Spam'));
    await _settle(tester);
    expect(find.text('Moved to Spam'), findsOne);
    expect(
      [
        for (final entry in app.store.outbox.all(second))
          if (entry.action case MoveAction(:final targetMailboxId))
            targetMailboxId,
      ],
      [junk.id],
    );
    expect(row('Your account is limited'), findsNothing);

    await tester.tap(find.text('Undo'));
    await _settle(tester);
    expect(row('Your account is limited'), findsOne);
  });

  testWidgets('the toolbar has Report spam', (tester) async {
    await show(tester);
    await open(tester, 'Site visit');
    if (find.byTooltip('Report spam').evaluate().isEmpty) {
      await tester.tap(find.byTooltip('More').last);
      await _settle(tester);
      expect(find.text('Report spam'), findsOne);
    }
  });
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 3; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 150)),
    );
    await tester.pump(const Duration(milliseconds: 300));
  }
}
