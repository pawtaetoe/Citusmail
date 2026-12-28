// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:io';

import 'package:citusmail/main.dart';
import 'package:citusmail/src/core/theme/citusmail_theme.dart';
import 'package:citusmail/src/features/accounts/state/setup_controller.dart';
import 'package:citusmail/src/features/accounts/ui/account_forms.dart';
import 'package:citusmail/src/features/accounts/ui/setup_page.dart';
import 'package:citusmail/src/services/app_services.dart';
import 'package:citusmail/src/services/secret_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_oauth/mail_oauth.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_setup/mail_setup.dart';
import 'package:mail_store/mail_store.dart';

DiscoveredSettings found({
  DiscoverySource source = DiscoverySource.httpAutoconfig,
  String host = 'example.com',
}) => DiscoveredSettings(
  email: 'me@example.com',
  imap: ServerCandidate(host, 993, ConnectionSecurity.implicitTls),
  smtp: ServerCandidate(host, 465, ConnectionSecurity.implicitTls),
  username: 'me@example.com',
  source: source,
);

final account = Account(
  id: const AccountId(1),
  email: 'me@example.com',
  username: 'me@example.com',
  imap: ServerSettings(
    host: 'example.com',
    port: 993,
    security: ConnectionSecurity.implicitTls,
  ),
  smtp: ServerSettings(
    host: 'example.com',
    port: 465,
    security: ConnectionSecurity.implicitTls,
  ),
  sortOrder: 0,
  createdAt: DateTime.utc(2026),
);

/// A controller with scripted discovery, verification and saving.
final class Script {
  DiscoveryResult discovery = DiscoveryResult(found());
  final verifications = <VerificationResult>[];
  final verified = <(DiscoveredSettings, String)>[];
  final saved = <(DiscoveredSettings, String, String?)>[];

  /// Thrown by the save, when set.
  Exception? saveError;

  /// What the hosting server lookup finds after a host name mismatch.
  String? hostingServer;
  final lookedUp = <(DiscoveredSettings, VerificationResult)>[];

  late final controller = SetupController(
    discover: (email, {askMozillaConsent, onStep}) async {
      onStep?.call(DiscoveryStep.providerFileSecure);
      return discovery;
    },
    verify: (settings, password) async {
      verified.add((settings, password));
      return verifications.isEmpty
          ? const VerificationResult.success()
          : verifications.removeAt(0);
    },
    save: (settings, password, {displayName}) async {
      if (saveError case final error?) throw error;
      saved.add((settings, password, displayName));
      return account;
    },
    findHostingServer: (settings, failure) async {
      lookedUp.add((settings, failure));
      return hostingServer;
    },
  );
}

/// What Namecheap's shared hosting presents for mail.example.com.
VerificationResult webHostingMismatch({ServerRole role = ServerRole.imap}) =>
    VerificationResult.failure(
      role,
      VerificationProblem.certificate,
      'TLS with mail.example.com failed: Hostname mismatch',
      tlsFailure: TlsFailure.hostnameMismatch,
      certificate: RejectedCertificate(
        subject: '/CN=*.web-hosting.com',
        issuer: '/CN=Sectigo RSA Domain Validation',
        validFrom: DateTime(2026),
        validUntil: DateTime(2027),
      ),
    );

Future<bool> noMozilla(String _) async => false;

void main() {
  group('SetupController', () {
    test('discover, confirm, verify, save', () async {
      final s = Script();
      await s.controller.start(
        email: ' me@example.com ',
        password: 'pw',
        displayName: ' Robin ',
        askMozillaConsent: noMozilla,
      );
      final review = s.controller.state as ReviewingSettings;
      expect(
        review.settings.needsConfirmation,
        isTrue,
        reason: 'found over HTTP',
      );
      await s.controller.useSettings(review.settings);
      expect(s.controller.state, isA<SetupDone>());
      expect(s.saved.single.$2, 'pw');
      expect(s.saved.single.$3, 'Robin');
    });

    test(
      'nothing found or OAuth-only leads to the manual form with a reason',
      () async {
        final s = Script()..discovery = const DiscoveryResult(null);
        await s.controller.start(
          email: 'a@x.example',
          password: 'pw',
          askMozillaConsent: noMozilla,
        );
        expect(
          (s.controller.state as EditingSettings).notice,
          contains('couldn\'t find'),
        );
        s.discovery = const DiscoveryResult(null, oauthOnly: true);
        await s.controller.start(
          email: 'a@x.example',
          password: 'pw',
          askMozillaConsent: noMozilla,
        );
        expect(
          (s.controller.state as EditingSettings).notice,
          contains('OAuth'),
        );
      },
    );

    test('a failed check is shown, and nothing is saved', () async {
      final s = Script()
        ..verifications.add(
          const VerificationResult.failure(
            ServerRole.imap,
            VerificationProblem.credentials,
            'no',
          ),
        );
      await s.controller.start(
        email: 'me@example.com',
        password: 'wrong',
        askMozillaConsent: noMozilla,
      );
      await s.controller.useSettings(found());
      expect(s.controller.state, isA<VerificationFailed>());
      expect(s.saved, isEmpty);
    });

    test(
      'the suggested host replaces the shared host on both servers',
      () async {
        final s = Script();
        await s.controller.start(
          email: 'me@example.com',
          password: 'pw',
          askMozillaConsent: noMozilla,
        );
        await s.controller.useSuggestedHost(
          found(host: 'mail.example.com'),
          ServerRole.imap,
          'business905.web-hosting.com',
        );
        final used = s.verified.last.$1;
        expect(used.imap.host, 'business905.web-hosting.com');
        expect(used.smtp.host, 'business905.web-hosting.com');
        expect(used.source, DiscoverySource.manual);
      },
    );

    test('a host name mismatch looks up the hosting server\'s own name, '
        'and only offers it', () async {
      final s = Script()
        ..verifications.add(webHostingMismatch())
        ..hostingServer = 'business905-5.web-hosting.com';
      await s.controller.start(
        email: 'me@example.com',
        password: 'pw',
        askMozillaConsent: noMozilla,
      );
      await s.controller.useSettings(found(host: 'mail.example.com'));
      final failed = s.controller.state as VerificationFailed;
      expect(failed.hostingServer, 'business905-5.web-hosting.com');
      expect(failed.suggestedHost, 'business905-5.web-hosting.com');
      expect(s.lookedUp.single.$1.imap.host, 'mail.example.com');
      // Nothing was switched or saved without the user.
      expect(s.verified, hasLength(1));
      expect(s.saved, isEmpty);
    });

    test('other problems don\'t look for a hosting server', () async {
      final s = Script()
        ..verifications.add(
          const VerificationResult.failure(
            ServerRole.imap,
            VerificationProblem.credentials,
            'no',
          ),
        )
        ..hostingServer = 'business905-5.web-hosting.com';
      await s.controller.start(
        email: 'me@example.com',
        password: 'pw',
        askMozillaConsent: noMozilla,
      );
      await s.controller.useSettings(found());
      expect((s.controller.state as VerificationFailed).hostingServer, isNull);
      expect(s.lookedUp, isEmpty);
    });

    test('a host name mismatch without a found name says where to look', () {
      final text = SetupText.problem(
        webHostingMismatch(),
        found(host: 'mail.example.com'),
      );
      expect(
        text,
        startsWith(
          'The certificate of mail.example.com is for *.web-hosting.com',
        ),
      );
      expect(text, contains('Shared hosting often uses its own server name'));
      expect(text, contains('cPanel: Email Accounts → Connect Devices'));
      final withName = SetupText.problem(
        webHostingMismatch(),
        found(host: 'mail.example.com'),
        hostingServer: 'business905-5.web-hosting.com',
      );
      expect(
        withName,
        contains(
          'Your mail is hosted on business905-5.web-hosting.com, and its '
          'certificate is valid for that name.',
        ),
      );
      expect(withName, isNot(contains('cPanel')));
    });

    test('Gmail: an app password loses its spaces; others are kept', () async {
      final s = Script()
        ..discovery = DiscoveryResult(
          KnownProvider.gmail.settingsFor('me@gmail.com'),
        );
      await s.controller.start(
        email: 'me@gmail.com',
        password: 'abcd efgh ijkl mnop',
        askMozillaConsent: noMozilla,
      );
      // A code already typed is checked straight away, on Gmail's servers.
      expect(s.verified.single.$2, 'abcdefghijklmnop');
      expect(s.verified.single.$1.imap.host, 'imap.gmail.com');
      expect(s.controller.state, isA<SetupDone>());

      final other = Script();
      await other.controller.start(
        email: 'me@example.com',
        password: 'abcd efgh ijkl mnop',
        askMozillaConsent: noMozilla,
      );
      await other.controller.useSettings(found());
      expect(other.verified.single.$2, 'abcd efgh ijkl mnop');
    });

    test('Gmail: refusals explain app passwords', () {
      final gmail = KnownProvider.gmail.settingsFor('me@gmail.com');
      final needs = SetupText.problem(
        const VerificationResult.failure(
          ServerRole.imap,
          VerificationProblem.appPasswordRequired,
          'x',
        ),
        gmail,
      );
      expect(needs, contains('Gmail doesn\'t let mail apps use'));
      expect(needs, contains('myaccount.google.com/apppasswords'));
      final wrong = SetupText.problem(
        const VerificationResult.failure(
          ServerRole.imap,
          VerificationProblem.credentials,
          'x',
        ),
        gmail,
      );
      expect(wrong, contains('didn\'t accept the app password'));
      expect(
        SetupText.problem(
          const VerificationResult.failure(
            ServerRole.imap,
            VerificationProblem.credentials,
            'x',
          ),
          found(),
        ),
        contains('user name or password'),
      );
    });

    test('an address already added: back to the form, saying so', () async {
      final s = Script()
        ..saveError = DuplicateAccountException('me@example.com');
      await s.controller.start(
        email: 'me@example.com',
        password: 'pw',
        askMozillaConsent: noMozilla,
      );
      await s.controller.useSettings(found());
      expect(
        (s.controller.state as EnteringCredentials).error,
        'This account is already added.',
      );
    });

    test('any other save failure: back to the form, in plain words', () async {
      final s = Script()..saveError = const FileSystemException('locked');
      await s.controller.start(
        email: 'me@example.com',
        password: 'pw',
        askMozillaConsent: noMozilla,
      );
      await s.controller.useSettings(found());
      expect(
        (s.controller.state as EnteringCredentials).error,
        'Couldn\'t save the account. It may have moved, or access was denied.',
      );
    });

    test('an empty password is caught before any network work', () async {
      final s = Script();
      await s.controller.start(
        email: 'me@example.com',
        password: '',
        askMozillaConsent: noMozilla,
      );
      expect((s.controller.state as EnteringCredentials).error, isNotNull);
    });
  });

  group('Cancel during a check', () {
    late Completer<DiscoveryResult> lookup;
    late Completer<VerificationResult> check;
    late Completer<Account> save;
    late List<bool> mozilla;
    late int saves;
    late SetupController controller;
    setUp(() {
      lookup = Completer();
      check = Completer();
      save = Completer();
      mozilla = [];
      saves = 0;
      controller = SetupController(
        discover: (email, {askMozillaConsent, onStep}) async {
          final result = await lookup.future;
          onStep?.call(DiscoveryStep.providerFileSecure);
          mozilla.add(await askMozillaConsent!('example.com'));
          return result;
        },
        verify: (settings, password) => check.future,
        save: (settings, password, {displayName}) {
          saves++;
          return save.future;
        },
      );
    });

    Future<void> start() => controller.start(
      email: 'me@example.com',
      password: 'pw',
      askMozillaConsent: (_) async => true,
    );

    // On the review step, with the password typed.
    Future<void> toReview() async {
      lookup.complete(DiscoveryResult(found()));
      await start();
    }

    test('the lookup: back to the address, its late answer dropped', () async {
      final running = start();
      expect(controller.state, isA<Discovering>());
      controller.cancelCheck();
      expect(controller.state, isA<EnteringCredentials>());
      expect(controller.email, 'me@example.com');

      lookup.complete(DiscoveryResult(found()));
      await running;
      expect(controller.state, isA<EnteringCredentials>());
      expect(mozilla, [false], reason: 'no longer asks or sends the domain');
    });

    test('the sign-in check: back to the step before, nothing saved', () async {
      await toReview();
      final running = controller.useSettings(found());
      expect(controller.state, isA<Verifying>());
      controller.cancelCheck();
      expect(controller.state, isA<ReviewingSettings>());

      check.complete(const VerificationResult.success());
      await running;
      expect(controller.state, isA<ReviewingSettings>());
      expect(saves, 0);
    });

    test('typed server settings are kept', () async {
      await toReview();
      controller.editSettings();
      unawaited(controller.useSettings(found(host: 'mail.example.com')));
      controller.cancelCheck();
      final editing = controller.state as EditingSettings;
      expect(editing.prefill?.imap.host, 'mail.example.com');
    });

    test('an older check doesn\'t answer for the one after it', () async {
      await toReview();
      final first = controller.useSettings(found());
      controller.cancelCheck();
      final old = check;
      check = Completer();
      final second = controller.useSettings(found());
      old.complete(const VerificationResult.success());
      await first;
      expect(controller.state, isA<Verifying>());
      expect(saves, 0);
      check.complete(const VerificationResult.success());
      save.complete(account);
      await second;
      expect(controller.state, isA<SetupDone>());
      expect(saves, 1);
    });

    test('too late while the account is being saved', () async {
      await toReview();
      final running = controller.useSettings(found());
      check.complete(const VerificationResult.success());
      await pumpEventQueue();
      controller.cancelCheck();
      expect(controller.state, isA<Verifying>());
      save.complete(account);
      await running;
      expect(controller.state, isA<SetupDone>());
    });

    testWidgets('a button, and system Back; none while saving', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: SetupPage(controller: controller, onDone: (_) {}),
        ),
      );
      unawaited(start());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Cancel'));
      await tester.pump();
      expect(controller.state, isA<EnteringCredentials>());

      lookup.complete(DiscoveryResult(found()));
      await tester.pump();
      controller.editSettings(found());
      controller.enterPasswordAgain(found());
      unawaited(controller.usePassword(found(), 'pw'));
      await tester.pump();
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(controller.state, isA<EnteringPassword>());

      unawaited(controller.usePassword(found(), 'pw'));
      check.complete(const VerificationResult.success());
      // The completers are made outside the test's fake time.
      await tester.runAsync(pumpEventQueue);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Saving the account…'), findsOneWidget);
      expect(find.text('Cancel'), findsNothing);
      await tester.binding.handlePopRoute();
      expect(controller.state, isA<Verifying>());
    });
  });

  group('SetupPage', () {
    Future<Script> pump(WidgetTester tester) async {
      final s = Script();
      await tester.pumpWidget(
        MaterialApp(
          home: SetupPage(controller: s.controller, onDone: (_) {}),
        ),
      );
      return s;
    }

    testWidgets('warns about settings found over an unencrypted connection', (
      tester,
    ) async {
      await pump(tester);
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Email address'),
        'me@example.com',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Password'),
        'pw',
      );
      // Continue turns on once both are valid.
      await tester.pump();
      // Under the first run's welcome.
      await tester.ensureVisible(find.text('Continue'));
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(find.text('Settings found'), findsOneWidget);
      expect(find.textContaining('unencrypted connection'), findsOneWidget);
      expect(find.text('Incoming (IMAP): example.com'), findsOneWidget);
      expect(find.text('I\'ve checked, continue'), findsOneWidget);
    });

    testWidgets('warns about settings from a mail host that DNS named', (
      tester,
    ) async {
      final s = await pump(tester);
      s.discovery = DiscoveryResult(
        DiscoveredSettings(
          email: 'me@example.com',
          imap: const ServerCandidate(
            'imap.mailhost.example',
            993,
            ConnectionSecurity.implicitTls,
          ),
          smtp: const ServerCandidate(
            'smtp.mailhost.example',
            465,
            ConnectionSecurity.implicitTls,
          ),
          username: 'me@example.com',
          source: DiscoverySource.httpsAutoconfig,
          mailHostDomain: 'mailhost.example',
        ),
      );
      await s.controller.start(
        email: 'me@example.com',
        password: 'pw',
        askMozillaConsent: noMozilla,
      );
      await tester.pumpAndSettle();
      expect(
        find.text('For me@example.com, from your domain\'s mail host.'),
        findsOneWidget,
      );
      expect(
        find.text(
          'Your domain\'s mail records led to these settings, and someone on '
          'your network could have changed those records. Check the server '
          'names below before continuing.',
        ),
        findsOneWidget,
      );
      // The file itself came over HTTPS.
      expect(find.textContaining('unencrypted connection'), findsNothing);
      expect(find.text('Incoming (IMAP): imap.mailhost.example'), findsOne);
      expect(find.text('I\'ve checked, continue'), findsOneWidget);
      expect(s.verified, isEmpty, reason: 'the password is not sent yet');
    });

    testWidgets('a certificate for another name offers to use that name', (
      tester,
    ) async {
      final s = await pump(tester);
      s.verifications.add(
        VerificationResult.failure(
          ServerRole.imap,
          VerificationProblem.certificate,
          'x',
          tlsFailure: TlsFailure.hostnameMismatch,
          certificate: RejectedCertificate(
            subject: '/CN=business905.web-hosting.com',
            issuer: '',
            validFrom: DateTime(2026),
            validUntil: DateTime(2027),
          ),
        ),
      );
      await s.controller.start(
        email: 'me@example.com',
        password: 'pw',
        askMozillaConsent: noMozilla,
      );
      await s.controller.useSettings(found(host: 'mail.example.com'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('is for business905.web-hosting.com'),
        findsOneWidget,
      );
      expect(
        find.text('Use business905.web-hosting.com instead'),
        findsOneWidget,
      );
    });

    testWidgets('the hosting server\'s own name is offered, and tapping it '
        'switches both servers and continues', (tester) async {
      final s = await pump(tester);
      s
        ..verifications.add(webHostingMismatch())
        ..hostingServer = 'business905-5.web-hosting.com';
      await s.controller.start(
        email: 'me@example.com',
        password: 'pw',
        askMozillaConsent: noMozilla,
      );
      await s.controller.useSettings(found(host: 'mail.example.com'));
      await tester.pumpAndSettle();
      expect(find.text('Couldn\'t sign in'), findsOneWidget);
      expect(
        find.textContaining(
          'Your mail is hosted on business905-5.web-hosting.com',
        ),
        findsOneWidget,
      );
      expect(find.text('Start over'), findsOneWidget);
      expect(find.text('Edit settings'), findsOneWidget);
      final use = find.widgetWithText(
        FilledButton,
        'Use business905-5.web-hosting.com',
      );
      expect(use, findsOneWidget);
      expect(s.saved, isEmpty, reason: 'nothing changes until tapped');

      await tester.tap(use);
      // The busy spinner never settles: just let the checks run.
      await tester.pump();
      await tester.pump();
      final used = s.verified.last.$1;
      expect(used.imap.host, 'business905-5.web-hosting.com');
      expect(used.smtp.host, 'business905-5.web-hosting.com');
      expect(used.imap.port, 993);
      expect(used.smtp.port, 465);
      expect(s.saved.single.$1.imap.host, 'business905-5.web-hosting.com');
      expect(s.controller.state, isA<SetupDone>());
    });

    testWidgets('without a found name, the error says where to find it', (
      tester,
    ) async {
      final s = await pump(tester);
      s.verifications.add(webHostingMismatch());
      await s.controller.start(
        email: 'me@example.com',
        password: 'pw',
        askMozillaConsent: noMozilla,
      );
      await s.controller.useSettings(found(host: 'mail.example.com'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Connect Devices'), findsOneWidget);
      expect(find.textContaining('Use '), findsNothing);
      expect(find.text('Start over'), findsOneWidget);
      expect(find.text('Edit settings'), findsOneWidget);
    });

    testWidgets('a Gmail address has no password field: the guide follows', (
      tester,
    ) async {
      await pump(tester);
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Email address'),
        'me@gmail.com',
      );
      await tester.pump();
      expect(find.widgetWithText(TextFormField, 'Password'), findsNothing);
      expect(find.byKey(const Key('gmail-hint')), findsOneWidget);
      // No Google sign-in in this build.
      expect(find.byKey(const Key('optional-sign-in')), findsNothing);
      await tester.ensureVisible(find.text('Continue'));
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(find.text('Connect your Gmail'), findsOneWidget);
    });

    testWidgets('an app password refusal offers to enter one', (tester) async {
      final s = await pump(tester);
      s.verifications.add(
        const VerificationResult.failure(
          ServerRole.imap,
          VerificationProblem.appPasswordRequired,
          'x',
        ),
      );
      await s.controller.start(
        email: 'me@example.com',
        password: 'my-password',
        askMozillaConsent: noMozilla,
      );
      await s.controller.useSettings(found());
      await tester.pumpAndSettle();
      expect(find.text('Enter an app password'), findsOneWidget);
    });

    testWidgets('the password field hides input by default', (tester) async {
      await pump(tester);
      final field = tester.widget<TextField>(
        find.descendant(
          of: find.widgetWithText(TextFormField, 'Password'),
          matching: find.byType(TextField),
        ),
      );
      expect(field.obscureText, isTrue);
      expect(field.enableSuggestions, isFalse);
    });

    testWidgets('setup fields use the app\'s standard input style', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1400, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final theme = CitusmailTheme.light();
      final s = Script();
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: SetupPage(controller: s.controller, onDone: (_) {}),
        ),
      );
      void expectThemeBorders() {
        final decorators = tester.widgetList<InputDecorator>(
          find.byType(InputDecorator),
        );
        expect(decorators, isNotEmpty);
        for (final d in decorators) {
          // A per-field border would replace the theme's rounded, borderless
          // fill with a heavier hairline box.
          expect(
            d.decoration.border,
            theme.inputDecorationTheme.border,
            reason: d.decoration.labelText,
          );
        }
      }

      expectThemeBorders();
      s.controller.editSettings();
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextFormField, 'Server'), findsWidgets);
      expectThemeBorders();
    });
  });

  group('setup keeps what was typed', () {
    final typed = DiscoveredSettings(
      email: 'me@example.com',
      imap: const ServerCandidate(
        'mail.typed.example',
        1993,
        ConnectionSecurity.implicitTls,
      ),
      smtp: const ServerCandidate(
        'send.typed.example',
        1465,
        ConnectionSecurity.startTls,
      ),
      username: 'robin',
      source: DiscoverySource.manual,
    );

    VerificationResult failure(VerificationProblem problem) =>
        VerificationResult.failure(ServerRole.imap, problem, 'x');

    Future<Script> pumpFailed(
      WidgetTester tester,
      VerificationProblem problem, {
      Size size = const Size(900, 1200),
      double text = 1,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final s = Script()
        ..discovery = const DiscoveryResult(null)
        ..verifications.add(failure(problem));
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(text)),
            child: child!,
          ),
          home: SetupPage(controller: s.controller, onDone: (_) {}),
        ),
      );
      await s.controller.start(
        email: 'me@example.com',
        password: 'first-pw',
        displayName: 'Robin',
        askMozillaConsent: noMozilla,
      );
      await s.controller.useSettings(typed);
      await tester.pumpAndSettle();
      return s;
    }

    Future<void> tap(WidgetTester tester, String label) async {
      await tester.ensureVisible(find.text(label));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      // The busy spinner never settles.
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }

    for (final (problem, button, label) in [
      (VerificationProblem.credentials, 'Enter the password again', 'Password'),
      (
        VerificationProblem.appPasswordRequired,
        'Enter an app password',
        'App password',
      ),
    ]) {
      testWidgets('$button asks only for that, and checks the same settings', (
        tester,
      ) async {
        final s = await pumpFailed(tester, problem);
        await tap(tester, button);
        expect(
          find.widgetWithText(TextFormField, 'Email address'),
          findsNothing,
        );
        final field = find.widgetWithText(TextFormField, label);
        final input = tester.widget<EditableText>(
          find.descendant(of: field, matching: find.byType(EditableText)),
        );
        expect(input.controller.text, isEmpty, reason: 'old one dropped');
        expect(input.obscureText, isTrue);

        await tester.enterText(field, 'second-pw');
        await tester.pump();
        await tap(tester, 'Check and continue');
        expect(s.verified, hasLength(2));
        expect(s.verified.last.$1, same(typed));
        expect(s.verified.last.$2, 'second-pw');
        expect(s.saved.single.$1, same(typed));
        expect(s.saved.single.$3, 'Robin');
      });
    }

    testWidgets('after a refused password, edited settings ask for it before '
        'any check', (tester) async {
      final s = await pumpFailed(tester, VerificationProblem.credentials);
      await tap(tester, 'Enter the password again');
      await tap(tester, 'Edit settings');
      expect(find.text('mail.typed.example'), findsOneWidget);
      await tap(tester, 'Check and continue');
      expect(s.verified, hasLength(1), reason: 'no empty password sent');
      expect(find.widgetWithText(TextFormField, 'Password'), findsOneWidget);
      // System Back keeps the settings too.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('mail.typed.example'), findsOneWidget);
    });

    for (final problem in VerificationProblem.values) {
      testWidgets('${problem.name}: system Back keeps the typed settings', (
        tester,
      ) async {
        await pumpFailed(tester, problem);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('mail.typed.example'), findsOneWidget);
        expect(find.text('send.typed.example'), findsOneWidget);
      });
    }

    testWidgets('Start over from the password step forgets everything', (
      tester,
    ) async {
      final s = await pumpFailed(tester, VerificationProblem.credentials);
      await tap(tester, 'Enter the password again');
      await tap(tester, 'Start over');
      expect(s.controller.state, isA<EnteringCredentials>());
      await s.controller.useSettings(typed);
      expect(s.verified, hasLength(1));
    });

    for (final problem in VerificationProblem.values) {
      final retries = switch (problem) {
        VerificationProblem.network ||
        VerificationProblem.busy ||
        VerificationProblem.webLoginRequired ||
        VerificationProblem.imapDisabled ||
        VerificationProblem.server => true,
        _ => false,
      };
      testWidgets('${problem.name}: Try again is '
          '${retries ? 'offered, with the same settings' : 'not offered'}', (
        tester,
      ) async {
        final s = await pumpFailed(tester, problem);
        if (!retries) {
          expect(find.text('Try again'), findsNothing);
          return;
        }
        await tap(tester, 'Try again');
        expect(s.verified.last.$1, same(typed));
        expect(s.verified.last.$2, 'first-pw');
        expect(s.saved.single.$1, same(typed));
      });
    }

    testWidgets('a failed sign-in is announced', (tester) async {
      await pumpFailed(tester, VerificationProblem.network);
      expect(
        tester.getSemantics(find.textContaining('Couldn\'t reach')),
        isSemantics(isLiveRegion: true),
      );
    });

    testWidgets('a form error is announced', (tester) async {
      final s = await pumpFailed(tester, VerificationProblem.network);
      s.controller.restart();
      await s.controller.start(
        email: 'me@example.com',
        password: '',
        askMozillaConsent: noMozilla,
      );
      await tester.pumpAndSettle();
      expect(
        tester.getSemantics(find.text('Enter your password.')),
        isSemantics(isLiveRegion: true),
      );
    });

    testWidgets('an own client ID error is announced', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: OwnClientForm(
                provider: OAuthProvider.google,
                error: 'That didn\'t work.',
                onSubmit: (_) {},
                onBack: () {},
              ),
            ),
          ),
        ),
      );
      expect(
        tester.getSemantics(find.text('That didn\'t work.')),
        isSemantics(isLiveRegion: true),
      );
    });

    testWidgets('the password step fits every width and text size', (
      tester,
    ) async {
      await pumpFailed(tester, VerificationProblem.credentials);
      await tap(tester, 'Enter the password again');
      for (final text in [1.0, 1.5, 2.0]) {
        tester.platformDispatcher.textScaleFactorTestValue = text;
        for (var width = 320.0; width <= 2560; width += 80) {
          for (final height in [360.0, 900.0]) {
            tester.view.physicalSize = Size(width, height);
            await tester.pump();
            expect(tester.takeException(), isNull, reason: '$width $text');
          }
        }
      }
      tester.platformDispatcher.clearTextScaleFactorTestValue();
    });
  });

  group('start-up problems', () {
    testWidgets('no keychain: explains instead of storing secrets unsafely', (
      tester,
    ) async {
      await tester.pumpWidget(
        CitusmailApp(
          startup: () async =>
              const StartupKeychainUnavailable('no secret service'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('A keychain is needed'), findsOneWidget);
    });

    testWidgets('an unexpected failure is shown, and Try again retries', (
      tester,
    ) async {
      var attempts = 0;
      final reported = <FlutterErrorDetails>[];
      final previous = FlutterError.onError;
      FlutterError.onError = reported.add;
      addTearDown(() => FlutterError.onError = previous);

      await tester.pumpWidget(
        CitusmailApp(
          startup: () async {
            attempts++;
            if (attempts == 1) throw StateError('disk on fire');
            return const StartupKeychainUnavailable('locked');
          },
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('Something unexpected went wrong. Try again.'),
        findsOneWidget,
      );
      expect(find.textContaining('disk on fire'), findsNothing);
      expect(reported.single.exception, isA<StateError>());

      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String?;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await tester.tap(find.text('Copy details'));
      await tester.pump();
      expect(copied, 'StateError: Bad state: disk on fire');
      expect(find.text('Details copied'), findsOneWidget);

      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(attempts, 2);
      expect(find.text('A keychain is needed'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('unreadable data offers a fresh start', (tester) async {
      await tester.pumpWidget(
        CitusmailApp(
          startup: () async => const StartupDataUnreadable('/tmp/x.db'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Start fresh'), findsOneWidget);
    });

    testWidgets('Start fresh can be tapped once, and a failure is shown', (
      tester,
    ) async {
      final reported = <FlutterErrorDetails>[];
      final previous = FlutterError.onError;
      FlutterError.onError = reported.add;
      addTearDown(() => FlutterError.onError = previous);
      final resets = <Completer<void>>[];
      var startups = 0;

      await tester.pumpWidget(
        CitusmailApp(
          startup: () async {
            startups++;
            return const StartupDataUnreadable('/tmp/x.db');
          },
          resetLocalData: (path) {
            final reset = Completer<void>();
            resets.add(reset);
            return reset.future;
          },
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Start fresh'));
      await tester.pump();
      await tester.tap(find.text('Start fresh'), warnIfMissed: false);
      await tester.pump();
      expect(resets, hasLength(1), reason: 'busy while deleting');

      resets.single.completeError(
        const FileSystemException('Cannot delete file', '/tmp/x.db'),
      );
      await tester.pump();
      expect(
        find.text(
          'The local data couldn\'t be deleted. It may have moved, or access '
          'was denied.',
        ),
        findsOneWidget,
      );
      expect(reported.single.exception, isA<FileSystemException>());
      expect(startups, 1, reason: 'no fresh start after a failed reset');

      await tester.tap(find.text('Start fresh'));
      await tester.pump();
      resets.last.complete();
      await tester.pumpAndSettle();
      expect(resets, hasLength(2));
      expect(startups, 2);
    });
  });

  group('setup checks what is typed', () {
    Future<Script> pump(WidgetTester tester) async {
      tester.view.physicalSize = const Size(900, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final s = Script();
      await tester.pumpWidget(
        MaterialApp(
          home: SetupPage(
            controller: s.controller,
            onDone: (_) {},
            onCancel: () {},
          ),
        ),
      );
      return s;
    }

    Future<void> type(WidgetTester tester, String label, String text) async {
      await tester.enterText(find.widgetWithText(TextFormField, label), text);
      await tester.pumpAndSettle();
    }

    VoidCallback? button(WidgetTester tester, String text) => tester
        .widget<FilledButton>(find.widgetWithText(FilledButton, text))
        .onPressed;

    testWidgets('the address: reason under the field, Continue off', (
      tester,
    ) async {
      final s = await pump(tester);
      expect(button(tester, 'Continue'), isNull, reason: 'nothing typed');
      await type(tester, 'Password', 'pw');
      for (final bad in ['me', 'me@', 'me@example', 'Me <me@x.example>']) {
        await type(tester, 'Email address', bad);
        expect(find.text('Enter an email address'), findsOneWidget);
        expect(button(tester, 'Continue'), isNull, reason: bad);
      }
      await type(tester, 'Email address', 'me@münchen.de');
      expect(find.textContaining('domain is written in plain'), findsOneWidget);
      expect(button(tester, 'Continue'), isNull);

      // The checked, trimmed address is what goes on.
      await type(tester, 'Email address', '  me@example.com ');
      expect(find.text('Enter an email address'), findsNothing);
      await tester.ensureVisible(find.text('Continue'));
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(s.controller.email, 'me@example.com');
      expect(s.controller.state, isA<ReviewingSettings>());
    });

    testWidgets('a name on two lines is pointed out', (tester) async {
      await pump(tester);
      await type(tester, 'Email address', 'me@example.com');
      await type(tester, 'Password', 'pw');
      expect(button(tester, 'Continue'), isNotNull);
      await type(
        tester,
        'Your name (optional)',
        'Robin\r\nBcc: x@evil.example',
      );
      expect(find.text('Keep it on one line.'), findsOneWidget);
      expect(button(tester, 'Continue'), isNull);
    });

    testWidgets('server settings: reasons, Save off, typed values on', (
      tester,
    ) async {
      final s = await pump(tester);
      await s.controller.start(
        email: 'me@example.com',
        password: 'pw',
        askMozillaConsent: noMozilla,
      );
      s.controller.editSettings();
      await tester.pumpAndSettle();
      expect(
        button(tester, 'Check and continue'),
        isNotNull,
        reason: 'defaults',
      );

      final host = find.widgetWithText(TextFormField, 'Server').first;
      final port = find.widgetWithText(TextFormField, 'Port').first;
      await tester.enterText(host, 'imap.example.com\r\nA1 LOGOUT');
      await tester.pumpAndSettle();
      expect(find.text('Enter a server name'), findsOneWidget);
      expect(button(tester, 'Check and continue'), isNull);
      await tester.enterText(host, 'https://imap.example.com');
      await tester.pumpAndSettle();
      expect(find.textContaining('without http://'), findsOneWidget);
      await tester.enterText(host, ' IMAP.RobinVale.cc ');
      await tester.enterText(port, '99999');
      await tester.pumpAndSettle();
      expect(find.text('Enter a port number'), findsOneWidget);
      expect(button(tester, 'Check and continue'), isNull);
      await tester.enterText(port, ' 143 ');

      // A carriage return (single-line fields drop only line feeds) would
      // end up in the login command.
      await type(tester, 'User name', 'me@example.com\rA2 LOGOUT');
      expect(find.text('Keep it on one line.'), findsOneWidget);
      expect(button(tester, 'Check and continue'), isNull);
      await type(tester, 'User name', 'me');
      await tester.ensureVisible(find.text('Check and continue'));
      await tester.tap(find.text('Check and continue'));
      await tester.pump();
      final (settings, password) = s.verified.single;
      expect(settings.imap.host, 'imap.robinvale.cc');
      expect(settings.imap.port, 143);
      expect(settings.username, 'me');
      expect(password, 'pw');
    });
  });

  test(
    'KeychainCredentials reads the account password, and reports a missing one',
    () async {
      final secrets = _MemorySecrets()..values[account.keychainKey] = 'secret';
      expect(await KeychainCredentials(secrets).passwordFor(account), 'secret');
      secrets.values.clear();
      expect(
        KeychainCredentials(secrets).passwordFor(account),
        throwsA(isA<ImapAuthenticationException>()),
      );
    },
  );

  test(
    'the app name is defined in one place',
    () => expect(appName, 'Citusmail'),
  );
}

final class _MemorySecrets implements SecretStore {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<void> delete(String key) async => values.remove(key);
}
