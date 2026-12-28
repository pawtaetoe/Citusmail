// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Accounts whose server refused the password or sign-in, in the sidebar.

import 'package:citusmail/src/core/theme/app_icons.dart';
import 'package:citusmail/src/core/theme/citusmail_theme.dart';
import 'package:citusmail/src/features/inbox/state/mail_controller.dart';
import 'package:citusmail/src/features/inbox/state/mail_location.dart';
import 'package:citusmail/src/features/inbox/ui/attention_sheet.dart';
import 'package:citusmail/src/features/inbox/ui/list_top_bar.dart';
import 'package:citusmail/src/features/inbox/ui/sidebar.dart';
import 'package:citusmail/src/features/settings/ui/feature_settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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

  /// An account's status mark, if any.
  Icon? markOf(WidgetTester tester, Account account) => tester
      .widgetList<Icon>(
        find.descendant(
          of: find.byKey(ValueKey('account-${account.id.value}')),
          matching: find.byWidgetPredicate(
            (w) =>
                w is Icon &&
                const [
                  AppIcons.problem,
                  AppIcons.offline,
                  AppIcons.sync,
                ].contains(w.icon),
          ),
        ),
      )
      .firstOrNull;

  testWidgets('a refused password: a red dot and "Password needed"', (
    tester,
  ) async {
    final reconnected = await show(tester);
    expect(find.text('Password needed'), findsNothing);

    refused(alice());
    await tester.pump();
    expect(find.text('Password needed'), findsOneWidget);
    expect(markOf(tester, alice())?.icon, AppIcons.problem);
    expect(markOf(tester, alice())?.color, colors.problem);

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
    expect(markOf(tester, alice())?.icon, AppIcons.problem);

    app.services.attention.debugEvent(
      AccountSynced(
        alice().id,
        AccountSyncReport(replay: const ReplayResult(), mailboxes: const {}),
      ),
    );
    await tester.pump();
    expect(find.text('Password needed'), findsNothing);
    expect(markOf(tester, alice()), isNull);
  });

  testWidgets('each state has its own mark, and its words', (tester) async {
    final semantics = tester.ensureSemantics();
    final bob = addBob();
    await show(tester);
    expect(markOf(tester, bob), isNull);
    for (final (event, icon, words) in [
      (AccountSyncStarted(bob.id), AppIcons.sync, 'Checking for mail…'),
      (
        AccountSyncFailed(
          bob.id,
          const SyncFailure(SyncFailureKind.network, 'x'),
        ),
        AppIcons.offline,
        'Offline, retrying',
      ),
      (
        AccountSyncFailed(
          bob.id,
          const SyncFailure(SyncFailureKind.server, 'x'),
        ),
        AppIcons.problem,
        'Server problem',
      ),
    ]) {
      controller.syncStatusController.debugEvent(event);
      await tester.pump();
      expect(markOf(tester, bob)?.icon, icon);
      expect(
        tester
            .getSemantics(find.bySemanticsLabel('Inbox of ${bob.email}'))
            .value,
        contains(words),
      );
    }
    await tester.pump(const Duration(minutes: 1)); // its timers run out
    semantics.dispose();
  });

  testWidgets('an account opens its inbox; only the arrow folds', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final bob = addBob();
    await show(tester);
    final arrow = find.byTooltip('Show folders of ${bob.email}');
    final row = find.bySemanticsLabel('Inbox of ${bob.email}');
    await tester.tap(find.text(bob.email));
    await tester.pumpAndSettle();
    expect(controller.location.value, InboxLocation(accountId: bob.id));
    expect(arrow, findsOneWidget);

    controller.goTo(const PinsLocation());
    await tester.pumpAndSettle();
    await tester.tap(arrow);
    await tester.pumpAndSettle();
    expect(controller.location.value, const PinsLocation());
    expect(find.byTooltip('Hide folders of ${bob.email}'), findsOneWidget);

    // Screen readers: the row opens too.
    tester.semantics.tap(find.semantics.byLabel('Inbox of ${bob.email}'));
    await tester.pumpAndSettle();
    expect(row, findsOneWidget);
    expect(controller.location.value, InboxLocation(accountId: bob.id));

    // Keyboard: the arrow folds, the row opens.
    controller.goTo(const PinsLocation());
    await tester.pumpAndSettle();
    Focus.of(
      tester.element(
        find.descendant(
          of: find.byTooltip('Hide folders of ${bob.email}'),
          matching: find.byIcon(AppIcons.expand),
        ),
      ),
    ).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(controller.location.value, const PinsLocation());
    expect(arrow, findsOneWidget);
    Focus.of(tester.element(find.text(bob.email))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(controller.location.value, InboxLocation(accountId: bob.id));
    semantics.dispose();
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

  testWidgets('the list\'s header names the account it can\'t update', (
    tester,
  ) async {
    final bob = addBob();
    await show(tester);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(body: StatusLine(controller: controller)),
      ),
    );
    failed(bob, SyncFailureKind.server);
    await tester.pump();
    expect(find.text('Can\'t update bob@citusmail.test'), findsOneWidget);

    // The others by number; one that is only offline doesn't count.
    failed(alice(), SyncFailureKind.network);
    await tester.pump();
    expect(find.text('Can\'t update bob@citusmail.test'), findsOneWidget);
    failed(alice(), SyncFailureKind.authentication);
    await tester.pump();
    expect(
      find.text('Can\'t update bob@citusmail.test · 1 other fails'),
      findsOneWidget,
    );
    final carol = app.store.accounts.add(
      NewAccount(
        email: 'carol@citusmail.test',
        username: 'carol',
        imap: bob.imap,
        smtp: bob.smtp,
      ),
    );
    failed(carol, SyncFailureKind.server);
    failed(bob, SyncFailureKind.authentication);
    await tester.pump();
    expect(
      find.text('Password not accepted (bob@citusmail.test) · 2 others fail'),
      findsOneWidget,
    );
    await tester.pump(const Duration(minutes: 1)); // its timers run out
  });

  testWidgets('a removed account no longer counts as failing', (tester) async {
    final bob = addBob();
    await show(tester);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(body: StatusLine(controller: controller)),
      ),
    );
    final left = alice();
    failed(bob, SyncFailureKind.server);
    failed(left, SyncFailureKind.server);
    await tester.pump();
    expect(find.textContaining('1 other fails'), findsOneWidget);

    app.store.accounts.remove(bob.id);
    controller.syncStatusController.forget(bob.id);
    // Its worker's last word comes too late to count.
    failed(bob, SyncFailureKind.server);
    await tester.pump();
    expect(find.text('Can\'t update ${left.email}'), findsOneWidget);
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
    final reconnected = await show(tester);
    refused(alice());
    await tester.pump();
    // One account says so on its own block only.
    expect(find.textContaining('accounts need attention'), findsNothing);

    refused(bob);
    await tester.pump();
    // It lists them, each with its fix.
    await tester.tap(find.text('2 accounts need attention'));
    await tester.pumpAndSettle();
    final sheet = find.byType(AttentionSheet);
    for (final account in [alice(), bob]) {
      expect(
        find.descendant(of: sheet, matching: find.text(account.email)),
        findsOneWidget,
      );
    }
    expect(find.byType(CheckingMailSheet), findsNothing);
    await tester.tap(find.text('Update password').last);
    await tester.pumpAndSettle();
    expect(sheet, findsNothing);
    expect([for (final a in reconnected) a.id], [bob.id]);
  });

  testWidgets('a server problem offers to try again', (tester) async {
    final bob = addBob();
    final reconnected = await show(tester);
    failed(alice(), SyncFailureKind.server);
    failed(bob, SyncFailureKind.security);
    await tester.pump();
    await tester.tap(find.text('2 accounts need attention'));
    await tester.pumpAndSettle();
    expect(find.text('Try again'), findsNWidgets(2));
    expect(find.text('Update password'), findsNothing);
    await tester.tap(find.text('Try again').first);
    await tester.pumpAndSettle();
    expect(find.byType(AttentionSheet), findsNothing);
    expect(reconnected, isEmpty);
    await tester.pump(const Duration(minutes: 1)); // its timers run out
  });
}
