// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:citusmail/src/core/theme/citusmail_theme.dart';
import 'package:citusmail/src/features/settings/ui/settings_page.dart';
import 'package:citusmail/src/features/settings/ui/vacation_page.dart';
import 'package:citusmail/src/services/app_services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_sync/mail_sync.dart';

import 'support/test_app.dart';

/// Answers with [state], or throws [failure]; keeps what was written.
final class _FakeResponder implements VacationResponder {
  VacationState state = const VacationState(VacationSupport.available);
  MailException? failure;
  final reads = <String>[];
  final written = <(String, VacationReply, Duration)>[];

  @override
  Future<VacationState> read(Account account) async {
    reads.add(account.email);
    if (failure case final e?) throw e;
    return state;
  }

  @override
  Future<void> write(
    Account account,
    VacationReply reply, {
    required Duration zone,
  }) async {
    if (failure case final e?) throw e;
    written.add((account.email, reply, zone));
  }
}

void main() {
  late TestApp app;
  late _FakeResponder responder;

  Future<void> show(WidgetTester tester, {Widget? home}) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: CitusmailTheme.light(),
        home: home ?? VacationPage(services: app.services),
      ),
    );
    await tester.pump();
  }

  Future<void> save(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('vacation-save')));
    await tester.pump();
    await tester.pump();
  }

  group('with a fake server', () {
    setUp(() async {
      responder = _FakeResponder();
      app = await TestApp.create(vacation: responder);
    });

    tearDown(() => app.dispose());

    testWidgets('reached from Settings, under Accounts', (tester) async {
      await show(
        tester,
        home: SettingsPage(services: app.services, isAndroid: false),
      );
      final tile = find.text('Out-of-office reply');
      await tester.scrollUntilVisible(
        tile,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(tile);
      await tester.pumpAndSettle();
      expect(find.byType(VacationPage), findsOneWidget);
      expect(find.text('Send an automatic reply'), findsOneWidget);
    });

    testWidgets('shows the reply on the server and saves changes', (
      tester,
    ) async {
      responder.state = VacationState(
        VacationSupport.available,
        reply: VacationReply(
          on: true,
          subject: 'Away "until" May',
          message: 'Back soon.',
          start: DateTime(2027, 5, 1),
          end: DateTime(2027, 5, 9),
        ),
        dates: true,
      );
      await show(tester);
      expect(find.text('Away "until" May'), findsOneWidget);
      expect(find.text('Back soon.'), findsOneWidget);
      expect(find.textContaining('First day: Sat, May 1'), findsOneWidget);
      expect(find.textContaining('Last day: Sun, May 9'), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('vacation-message')),
        'Away.\nAsk "Bob" meanwhile.',
      );
      // Clearing the last day: until turned off.
      await tester.tap(find.byTooltip('Clear the last day'));
      await tester.pump();
      expect(find.textContaining('Until I turn it off'), findsOneWidget);
      await save(tester);

      final (email, reply, zone) = responder.written.single;
      expect(email, 'alice@citusmail.test');
      expect(
        reply,
        VacationReply(
          on: true,
          subject: 'Away "until" May',
          message: 'Away.\nAsk "Bob" meanwhile.',
          start: DateTime(2027, 5, 1),
        ),
      );
      expect(zone, DateTime.now().timeZoneOffset);
      expect(find.text('Out-of-office reply saved.'), findsOneWidget);
    });

    testWidgets('a new reply needs a subject and a message', (tester) async {
      await show(tester);
      await tester.enterText(
        find.byKey(const ValueKey('vacation-subject')),
        '',
      );
      await save(tester);
      expect(find.text('Write a subject.'), findsOneWidget);
      expect(find.text('Write the reply.'), findsOneWidget);
      expect(responder.written, isEmpty);
    });

    testWidgets('turned off, its text is still saved', (tester) async {
      responder.state = VacationState(
        VacationSupport.available,
        reply: VacationReply(on: true, subject: 'Away', message: 'Hi.'),
      );
      await show(tester);
      await tester.tap(find.byKey(const ValueKey('vacation-on')));
      await tester.pump();
      expect(find.text('Off. The text is kept for next time.'), findsOneWidget);
      await save(tester);
      expect(
        responder.written.single.$2,
        VacationReply(on: false, subject: 'Away', message: 'Hi.'),
      );
      expect(find.text('Out-of-office reply off.'), findsOneWidget);
    });

    testWidgets('without the date extensions, no dates are offered', (
      tester,
    ) async {
      await show(tester);
      expect(find.byKey(const ValueKey('vacation-start')), findsNothing);
      expect(find.textContaining('cannot limit it to dates'), findsOneWidget);
    });

    testWidgets('a failed save says so and keeps the form', (tester) async {
      await show(tester);
      await tester.enterText(
        find.byKey(const ValueKey('vacation-message')),
        'Away.',
      );
      responder.failure = const MailProtocolException('NO');
      await save(tester);
      expect(find.textContaining('Could not save the reply'), findsOneWidget);
      expect(find.text('Away.'), findsOneWidget);
    });

    testWidgets('a failed read offers to try again', (tester) async {
      responder.failure = const MailConnectionException('down');
      await show(tester);
      expect(find.text('Try again'), findsOneWidget);
      responder.failure = null;
      await tester.tap(find.text('Try again'));
      await tester.pump();
      await tester.pump();
      expect(find.text('Send an automatic reply'), findsOneWidget);
      expect(responder.reads, hasLength(2));
    });

    for (final (support, hint) in [
      (VacationSupport.notSupported, 'does not let apps manage its rules'),
      (VacationSupport.noVacation, 'has rules, but no out-of-office reply'),
    ]) {
      testWidgets('${support.name}: not supported by this server', (
        tester,
      ) async {
        responder.state = VacationState(support);
        await show(tester);
        expect(find.text('Not supported by this server'), findsOneWidget);
        expect(find.textContaining(hint), findsOneWidget);
        expect(find.byKey(const ValueKey('vacation-save')), findsNothing);
      });
    }

    testWidgets('Gmail: set in its web settings, without asking', (
      tester,
    ) async {
      app.store.accounts.add(
        NewAccount(
          email: 'robin@gmail.com',
          username: 'robin@gmail.com',
          imap: ServerSettings(
            host: 'imap.gmail.com',
            port: 993,
            security: ConnectionSecurity.implicitTls,
          ),
          smtp: ServerSettings(
            host: 'smtp.gmail.com',
            port: 465,
            security: ConnectionSecurity.implicitTls,
          ),
        ),
      );
      await show(tester);
      await tester.tap(find.text('alice@citusmail.test'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('robin@gmail.com').last);
      await tester.pumpAndSettle();
      expect(find.text('Set it in Gmail'), findsOneWidget);
      expect(find.textContaining("Gmail's settings on the web"), findsOne);
      expect(responder.reads, ['alice@citusmail.test']);
    });
  });

  group('with no server', () {
    setUp(() async => app = await TestApp.create());

    tearDown(() => app.dispose());

    testWidgets('one that cannot be reached is not supported', (tester) async {
      await show(tester);
      await tester.pump();
      expect(find.text('Not supported by this server'), findsOneWidget);
    });

    test('the app saves through the sync worker', () async {
      // Built as the app builds it: no responder of its own, so a save
      // takes turns with the worker's server rules.
      final worker = app.services.worker;
      final services = AppServices(
        app.services.store,
        app.services.secrets,
        worker,
      );
      expect(services.vacation, same(worker.vacation));
      await expectLater(
        services.vacation.write(
          app.services.store.accounts.all().single,
          VacationReply(on: true, subject: 'Away', message: 'Back soon.'),
          zone: Duration.zero,
        ),
        throwsA(isA<MailException>()),
        reason: 'the worker cannot reach the server',
      );
    });
  });
}
