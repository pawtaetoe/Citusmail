// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:citusmail/src/core/theme/citusmail_theme.dart';
import 'package:citusmail/src/features/compose/state/compose_controller.dart';
import 'package:citusmail/src/features/compose/ui/compose_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_compose/mail_compose.dart';
import 'package:mail_protocol/mail_protocol.dart';

import 'support/test_app.dart';

const _wren = MailAddress(
  displayName: 'Wren Okafor',
  localPart: 'wren',
  domain: 'tidepool.example',
);

void main() {
  late TestApp app;
  setUp(() async => app = await TestApp.create());
  tearDown(() => app.dispose());

  List<Draft> saved() => app.services.drafts.onDevice();

  Draft newDraft() => Draft(accountId: app.store.accounts.all().single.id);

  Draft reply() => Draft(
    accountId: app.store.accounts.all().single.id,
    to: const [_wren],
    subject: 'Re: Kayak trip',
    quote: 'On Sat, Wren wrote:\n> Are you in for Sunday?',
    inReplyTo: 'kayak-trip@tidepool.example',
  );

  Future<ComposeController> open(WidgetTester tester, Draft draft) async {
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final c = ComposeController(app.services, draft);
    addTearDown(c.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: CitusmailTheme.light(),
        home: Scaffold(body: ComposePage(controller: c)),
      ),
    );
    await tester.pump();
    return c;
  }

  Finder body() => find.widgetWithText(TextField, 'Write your message');

  Future<void> goAway(WidgetTester tester) async {
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump();
  }

  Future<void> comeBack(WidgetTester tester) async {
    for (final state in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump();
  }

  testWidgets('the last edits are saved when the app is paused', (
    tester,
  ) async {
    await open(tester, newDraft());
    await tester.enterText(body(), 'Bring the dry bags.');
    await tester.pump(const Duration(milliseconds: 500));
    expect(saved(), isEmpty, reason: 'autosave still waits');

    await goAway(tester);
    expect(saved().single.body, 'Bring the dry bags.');

    await comeBack(tester);
    await tester.enterText(body(), 'Bring the dry bags and a map.');
    await tester.pump(ComposeController.autosaveDelay);
    expect(
      saved().single.body,
      'Bring the dry bags and a map.',
      reason: 'the same draft is updated, not a second one',
    );
  });

  testWidgets('the app paused with nothing waiting saves nothing', (
    tester,
  ) async {
    await open(tester, reply());
    await goAway(tester);
    await comeBack(tester);
    await tester.pump(ComposeController.autosaveDelay);
    expect(saved(), isEmpty, reason: 'an untouched reply is not a draft');
  });

  testWidgets('the last edits are saved when the window goes away', (
    tester,
  ) async {
    await open(tester, newDraft());
    await tester.enterText(body(), 'Low tide is at 9.');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpWidget(const SizedBox());
    expect(saved().single.body, 'Low tide is at 9.');

    await tester.pump(ComposeController.autosaveDelay);
    expect(saved(), hasLength(1), reason: 'no second copy');
  });

  test('disposing the controller saves the last edit once', () {
    final c = ComposeController(app.services, reply())..setBody('I am in.');
    c.dispose();
    expect(saved().single.body, 'I am in.');
  });
}
