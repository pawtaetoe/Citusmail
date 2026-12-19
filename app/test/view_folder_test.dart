// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Views like Gmail's Starred sync only when opened. Until that sync has
// worked, an empty list is not "No messages here.": it shows rows on
// their way, or, when the sync failed, why and a way to try again.

import 'package:citusmail/src/core/theme/citusmail_theme.dart';
import 'package:citusmail/src/core/widgets/skeleton_rows.dart';
import 'package:citusmail/src/features/inbox/state/location_controller.dart';
import 'package:citusmail/src/features/inbox/state/mail_controller.dart';
import 'package:citusmail/src/features/inbox/state/mail_location.dart';
import 'package:citusmail/src/features/inbox/ui/mail_shell.dart';
import 'package:citusmail/src/features/inbox/ui/message_list_pane.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';

import 'support/test_app.dart';

void main() {
  late TestApp app;
  setUp(() async => app = await TestApp.create());
  tearDown(() => app.dispose());

  const empty = 'No messages here.';
  final failed = find.textContaining("Couldn't load this folder.");
  final loading = find.byType(SkeletonRows);

  /// The test account's folders, and a Starred view like Gmail's.
  StoredMailbox addStarred() {
    final accountId = app.store.accounts.all().single.id;
    final boxes = app.store.mailboxes.replaceAll(accountId, [
      for (final (name, attributes) in [
        ('INBOX', const <String>{}),
        ('Drafts', const {r'\Drafts'}),
        ('Sent', const {r'\Sent'}),
        ('Archive', const {r'\Archive'}),
        ('Junk', const {r'\Junk'}),
        ('Projects', const <String>{}),
        ('Starred', const {r'\Flagged'}),
      ])
        ImapMailboxInfo(
          encodedName: name,
          delimiter: '/',
          attributes: attributes,
        ),
    ]);
    return boxes.firstWhere((b) => b.encodedName == 'Starred');
  }

  Future<MailController> show(WidgetTester tester) async {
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
    return tester
        .widget<MessageListPane>(find.byType(MessageListPane))
        .controller;
  }

  /// Lets the sync worker (another isolate) answer.
  Future<void> waitFor(WidgetTester tester, Finder finder) async {
    for (var i = 0; i < 100 && finder.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }
  }

  testWidgets('while its first sync runs: rows on their way, not empty', (
    tester,
  ) async {
    final starred = addStarred();
    expect(starred.isView, isTrue);
    final controller = await show(tester);
    controller.goTo(FolderLocation(starred.id, starred.accountId));
    await tester.pump();
    expect(controller.locationController.viewLoad.value, ViewLoad.loading);
    expect(loading, findsOneWidget);
    expect(find.text(empty), findsNothing);
    await waitFor(tester, failed);
  });

  testWidgets('the sync failed (offline): why, and Try again syncs again', (
    tester,
  ) async {
    final starred = addStarred();
    final controller = await show(tester);
    controller.goTo(FolderLocation(starred.id, starred.accountId));
    await tester.pump();
    await waitFor(tester, failed);
    expect(failed, findsOneWidget);
    expect(find.text(empty), findsNothing);
    expect(loading, findsNothing);

    await tester.tap(find.text('Try again'));
    await tester.pump();
    expect(controller.locationController.viewLoad.value, ViewLoad.loading);
    expect(loading, findsOneWidget);
    expect(failed, findsNothing);

    // Still offline: it says so again.
    await waitFor(tester, failed);
    expect(failed, findsOneWidget);
  });

  testWidgets('empty after a sync that worked: "No messages here."', (
    tester,
  ) async {
    final starred = addStarred();
    final controller = await show(tester);
    controller.goTo(FolderLocation(starred.id, starred.accountId));
    // As a sync that worked leaves it, before the worker answers.
    app.store.mailboxes.saveSyncState(
      starred.id,
      MailboxSyncState(uidValidity: 1, uidNext: 1, lastSyncAt: DateTime.now()),
    );
    await tester.pump();
    final done = find.text(empty);
    await waitFor(tester, done);
    expect(done, findsOneWidget);
    expect(controller.locationController.viewLoad.value, ViewLoad.idle);
    expect(failed, findsNothing);
    expect(loading, findsNothing);
  });

  testWidgets('an ordinary folder is not synced on opening', (tester) async {
    final controller = await show(tester);
    final projects = app.store.mailboxes
        .forAccount(app.store.accounts.all().single.id)
        .firstWhere((b) => b.encodedName == 'Projects');
    controller.goTo(FolderLocation(projects.id, projects.accountId));
    await tester.pump();
    expect(controller.locationController.viewLoad.value, ViewLoad.idle);
    expect(find.text(empty), findsOneWidget);
  });
}
