// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// A message that was sent, but whose copy in the Sent folder is missing.

import 'package:citusmail/src/core/theme/citusmail_theme.dart';
import 'package:citusmail/src/features/compose/state/outbox_controller.dart';
import 'package:citusmail/src/features/inbox/state/mail_controller.dart';
import 'package:citusmail/src/features/inbox/ui/outbox_tile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_compose/mail_compose.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';

import 'support/test_app.dart';

void main() {
  late TestApp app;
  late MailController controller;
  setUp(() async {
    app = await TestApp.create();
    controller = MailController(app.services);
  });
  tearDown(() {
    controller.dispose();
    return app.dispose();
  });

  OutboxEntry sent() {
    app.services.sender.send(
      Draft(
        accountId: app.store.accounts.all().single.id,
        to: const [MailAddress(localPart: 'bob', domain: 'x.example')],
        subject: 'Trip photos',
        body: 'Here they are.',
      ),
    );
    final entry = app.store.outbox.sends().single;
    app.store.outbox.updateAction(
      entry.id,
      (entry.action as SendAction).markAccepted(),
    );
    return app.store.outbox.byId(entry.id)!;
  }

  OutboxEntry copyFailed() {
    final entry = sent();
    app.store.outbox.retryLater(
      entry.id,
      'It was sent, but not saved to your Sent folder: quota exceeded',
      DateTime.now().add(const Duration(hours: 6)),
    );
    return app.store.outbox.byId(entry.id)!;
  }

  Future<void> show(WidgetTester tester, OutboxEntry entry) =>
      tester.pumpWidget(
        MaterialApp(
          theme: CitusmailTheme.light(),
          home: Scaffold(
            body: OutboxTile(entry: entry, controller: controller),
          ),
        ),
      );

  test('can\'t go back to compose', () {
    final entry = sent();
    expect(OutboxController.canEdit(entry), isFalse);
  });

  testWidgets('says it was sent, with Retry saving and Dismiss', (
    tester,
  ) async {
    await show(tester, copyFailed());
    expect(find.textContaining('It was sent, but not saved'), findsOneWidget);
    expect(find.textContaining('Will try again'), findsNothing);
    expect(find.byTooltip('Retry saving'), findsOneWidget);
    expect(find.byTooltip('Dismiss'), findsOneWidget);
    expect(find.byTooltip('Edit'), findsNothing);
    expect(find.byTooltip('Delete'), findsNothing);
  });

  testWidgets('one marked failed by an older version says the same', (
    tester,
  ) async {
    final entry = sent();
    app.store.outbox.markFailed(entry.id, 'quota exceeded');
    await show(tester, app.store.outbox.byId(entry.id)!);
    expect(
      find.textContaining(
        'It was sent, but not saved to your Sent folder: quota exceeded',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('Not sent'), findsNothing);
    expect(find.byTooltip('Edit'), findsNothing);
  });

  testWidgets('while its copy is first saved, there is nothing to do', (
    tester,
  ) async {
    await show(tester, sent());
    expect(find.textContaining('Sent. Saving a copy…'), findsOneWidget);
    expect(find.byTooltip('Dismiss'), findsNothing);
  });

  testWidgets('Retry saving tries at once', (tester) async {
    final entry = copyFailed();
    await show(tester, entry);
    await tester.tap(find.byTooltip('Retry saving'));
    final now = app.store.outbox.byId(entry.id)!;
    expect(now.notBefore.isAfter(DateTime.now()), isFalse);
    await show(tester, now);
    expect(find.textContaining('Sent. Saving a copy…'), findsOneWidget);
    expect(find.byTooltip('Dismiss'), findsOneWidget);
  });

  testWidgets('Dismiss takes it out of the Outbox, with Undo', (tester) async {
    VoidCallback? takeBack;
    controller.onNotice = (_, {undo}) => takeBack = undo;
    await show(tester, copyFailed());
    await tester.tap(find.byTooltip('Dismiss'));
    expect(app.store.outbox.sends(), isEmpty);
    takeBack!();
    expect(app.store.outbox.sends(), hasLength(1));
  });
}
