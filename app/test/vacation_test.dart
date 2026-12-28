// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:citusmail/src/core/theme/citusmail_theme.dart';
import 'package:citusmail/src/features/settings/ui/settings_page.dart';
import 'package:citusmail/src/features/settings/ui/vacation_page.dart';
import 'package:citusmail/src/services/app_services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_sync/mail_sync.dart';

import 'support/second_account.dart';
import 'support/test_app.dart';

/// Answers with [state], or throws [failure]; keeps what was written.
final class _FakeResponder implements VacationResponder {
  VacationState state = const VacationState(VacationSupport.available);
  MailException? failure;

  /// While set, writes end only once it completes.
  Completer<void>? slow;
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
    await slow?.future;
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

    testWidgets('with no reply on the server it starts off', (tester) async {
      await show(tester);
      SwitchListTile on() =>
          tester.widget(find.byKey(const ValueKey('vacation-on')));
      expect(on().value, isFalse);
      expect(find.text('Off. Senders get no reply.'), findsOneWidget);

      // Saving the text alone says that nothing is sent yet.
      await tester.enterText(
        find.byKey(const ValueKey('vacation-message')),
        'Away.',
      );
      await save(tester);
      expect(responder.written.single.$2.on, isFalse);
      expect(
        find.text('Out-of-office reply saved, but not turned on.'),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('vacation-on')));
      await tester.pump();
      await save(tester);
      expect(responder.written.last.$2.on, isTrue);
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
      responder.failure = const MailConnectionException('down');
      await save(tester);
      expect(find.textContaining('Check the connection'), findsOneWidget);
      expect(find.text('Away.'), findsOneWidget);
    });

    testWidgets('a refused save does not blame the connection', (tester) async {
      await show(tester);
      await tester.enterText(
        find.byKey(const ValueKey('vacation-message')),
        'Away.',
      );
      responder.failure = const MailProtocolException('NO');
      await save(tester);
      expect(
        find.text('Your mail server refused the out-of-office reply.'),
        findsOneWidget,
      );
    });

    // Opens the page over another one, so that Back has somewhere to go.
    Future<void> open(WidgetTester tester) async {
      await show(
        tester,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (_) => VacationPage(services: app.services),
                ),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
    }

    Future<void> type(WidgetTester tester, String text) async {
      await tester.enterText(
        find.byKey(const ValueKey('vacation-message')),
        text,
      );
      await tester.pump();
    }

    testWidgets('Back with nothing changed closes at once', (tester) async {
      await open(tester);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(VacationPage), findsNothing);
      expect(find.text('Discard changes?'), findsNothing);
    });

    testWidgets('Back with typed text asks first', (tester) async {
      await open(tester);
      await type(tester, 'Away.');
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Discard changes?'), findsOneWidget);
      await tester.tap(find.text('Keep editing'));
      await tester.pumpAndSettle();
      expect(find.text('Away.'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Discard'));
      await tester.pumpAndSettle();
      expect(find.byType(VacationPage), findsNothing);
      expect(responder.written, isEmpty);
    });

    testWidgets('a failed save still asks, a saved one does not', (
      tester,
    ) async {
      await open(tester);
      await type(tester, 'Away.');
      responder.failure = const MailProtocolException('NO');
      await save(tester);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Keep editing'));
      await tester.pumpAndSettle();

      responder.failure = null;
      await save(tester);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(VacationPage), findsNothing);
    });

    for (final (outcome, failure, notice) in [
      ('saved', null, 'Out-of-office reply saved, but not turned on.'),
      (
        'refused',
        const MailProtocolException('NO'),
        'Your mail server refused the out-of-office reply.',
      ),
      (
        'connection lost',
        const MailConnectionException('down'),
        'Could not confirm that the out-of-office reply was saved. Check the '
            'connection and try again.',
      ),
    ]) {
      testWidgets('Back during a save leaves without offering Discard, then '
          'tells how it ended: $outcome', (tester) async {
        await open(tester);
        await type(tester, 'Away.');
        responder
          ..failure = failure
          ..slow = Completer();
        await save(tester);
        await tester.pageBack();
        // The page's busy button never settles.
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(find.text('Discard changes?'), findsNothing);
        expect(find.byType(VacationPage), findsNothing);
        expect(find.text(notice), findsNothing);

        responder.slow!.complete();
        await tester.pumpAndSettle();
        expect(find.text(notice), findsOneWidget);
        expect(responder.written, hasLength(failure == null ? 1 : 0));
      });
    }

    testWidgets('a save that ends on another account names its own', (
      tester,
    ) async {
      addSecondAccount(app.store, subjects: const []);
      await open(tester);
      await type(tester, 'Away.');
      responder.slow = Completer();
      await save(tester);
      await tester.pageBack();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('alice@citusmail.test'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('bob@citusmail.test').last);
      await tester.pumpAndSettle();
      await type(tester, 'Bob is away.');

      responder.slow!.complete();
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Out-of-office reply for alice@citusmail.test saved, but not '
          'turned on.',
        ),
        findsOneWidget,
      );
      expect(responder.written.single.$1, 'alice@citusmail.test');
      expect(find.text('Bob is away.'), findsOneWidget);
    });

    testWidgets('another account asks before dropping typed text', (
      tester,
    ) async {
      addSecondAccount(app.store, subjects: const []);
      await show(tester);
      await type(tester, 'Away.');
      Future<void> pick() async {
        await tester.tap(find.text('alice@citusmail.test'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('bob@citusmail.test').last);
        await tester.pumpAndSettle();
      }

      await pick();
      expect(find.text('Discard changes?'), findsOneWidget);
      await tester.tap(find.text('Keep editing'));
      await tester.pumpAndSettle();
      expect(find.text('Away.'), findsOneWidget);
      expect(responder.reads, ['alice@citusmail.test']);

      await pick();
      await tester.tap(find.text('Discard'));
      await tester.pumpAndSettle();
      expect(responder.reads.last, 'bob@citusmail.test');
      expect(find.text('Away.'), findsNothing);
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
