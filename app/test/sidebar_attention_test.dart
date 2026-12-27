// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Accounts whose server refused the password or sign-in, in the sidebar.

import 'package:citusmail/src/core/theme/citusmail_theme.dart';
import 'package:citusmail/src/features/inbox/state/mail_controller.dart';
import 'package:citusmail/src/features/inbox/ui/sidebar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_sync/mail_sync.dart';

import 'support/test_app.dart';

void main() {
  late TestApp app;
  final theme = CitusmailTheme.light();
  final colors = theme.extension<SidebarColors>()!;

  setUp(() async => app = await TestApp.create());
  tearDown(() => app.dispose());

  Account alice() => app.store.accounts.all().first;

  Account addBob({String? oauthProvider}) => app.store.accounts.add(
    NewAccount(
      email: 'bob@citusmail.test',
      username: 'bob@citusmail.test',
      oauthProvider: oauthProvider,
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

  void refused(Account account) => app.services.attention.debugEvent(
    AccountSyncFailed(
      account.id,
      const SyncFailure(SyncFailureKind.authentication, 'x'),
    ),
  );

  late MailController controller;

  /// The sidebar alone; returns the accounts asked to reconnect.
  Future<List<Account>> show(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    controller = MailController(app.services);
    addTearDown(controller.dispose);
    final reconnected = <Account>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(
          body: SizedBox(
            width: 280,
            child: Sidebar(
              controller: controller,
              onAddAccount: () {},
              onRemoveAccount: (_) {},
              onReconnectAccount: reconnected.add,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    return reconnected;
  }

  /// An account's status dot.
  Color dotOf(WidgetTester tester, Account account) {
    final dot = tester.widget<Container>(
      find
          .descendant(
            of: find.byKey(ValueKey('account-${account.id.value}')),
            matching: find.byWidgetPredicate(
              (w) =>
                  w is Container &&
                  w.decoration is BoxDecoration &&
                  (w.decoration! as BoxDecoration).shape == BoxShape.circle,
            ),
          )
          .first,
    );
    return (dot.decoration! as BoxDecoration).color!;
  }

  testWidgets('a refused password: a red dot and "Password needed"', (
    tester,
  ) async {
    final reconnected = await show(tester);
    expect(find.text('Password needed'), findsNothing);

    refused(alice());
    await tester.pump();
    expect(find.text('Password needed'), findsOneWidget);
    expect(dotOf(tester, alice()), colors.problem);

    // A tap on the line asks for the new password.
    await tester.tap(find.text('Password needed'));
    await tester.pump();
    expect([for (final a in reconnected) a.id], [alice().id]);
  });

  testWidgets('a sign-in account says "Sign in needed"', (tester) async {
    final bob = addBob(oauthProvider: 'microsoft');
    final reconnected = await show(tester);
    refused(bob);
    await tester.pump();
    expect(find.text('Sign in needed'), findsOneWidget);
    expect(find.text('Password needed'), findsNothing);
    await tester.tap(find.text('Sign in needed'));
    await tester.pump();
    expect([for (final a in reconnected) a.id], [bob.id]);
  });

  testWidgets('a retry keeps it; a working sync clears it', (tester) async {
    await show(tester);
    refused(alice());
    app.services.attention.debugEvent(AccountSyncStarted(alice().id));
    await tester.pump();
    expect(find.text('Password needed'), findsOneWidget);
    expect(dotOf(tester, alice()), colors.problem);

    app.services.attention.debugEvent(
      AccountSynced(
        alice().id,
        AccountSyncReport(replay: const ReplayResult(), mailboxes: const {}),
      ),
    );
    await tester.pump();
    expect(find.text('Password needed'), findsNothing);
    expect(dotOf(tester, alice()), isNot(colors.problem));
  });

  void failed(Account account, SyncFailureKind kind) => controller
      .syncStatusController
      .debugEvent(AccountSyncFailed(account.id, SyncFailure(kind, 'x')));

  testWidgets('accounts that are only offline need no attention', (
    tester,
  ) async {
    final bob = addBob();
    await show(tester);
    failed(alice(), SyncFailureKind.network);
    failed(bob, SyncFailureKind.network);
    await tester.pump();
    expect(find.text('Offline, retrying'), findsNWidgets(2));
    expect(find.textContaining('need attention'), findsNothing);

    failed(alice(), SyncFailureKind.server);
    failed(bob, SyncFailureKind.security);
    await tester.pump();
    expect(find.text('2 accounts need attention'), findsOneWidget);
    await tester.pump(const Duration(minutes: 1)); // its timers run out
  });

  testWidgets('offline, a refused password still counts', (tester) async {
    final bob = addBob();
    await show(tester);
    for (final account in [alice(), bob]) {
      refused(account);
      failed(account, SyncFailureKind.network);
    }
    await tester.pump();
    expect(find.text('2 accounts need attention'), findsOneWidget);
    await tester.pump(const Duration(minutes: 1)); // its timers run out
  });

  testWidgets('the summary counts the accounts that need a password', (
    tester,
  ) async {
    final bob = addBob();
    await show(tester);
    refused(alice());
    await tester.pump();
    // One account says so on its own block only.
    expect(find.textContaining('accounts need attention'), findsNothing);

    refused(bob);
    await tester.pump();
    expect(find.text('2 accounts need attention'), findsOneWidget);
  });
}
