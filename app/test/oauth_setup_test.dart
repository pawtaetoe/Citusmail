// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:citusmail/src/features/accounts/state/setup_controller.dart';
import 'package:citusmail/src/features/accounts/ui/setup_page.dart';
import 'package:citusmail/src/services/secret_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_oauth/mail_oauth.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_setup/mail_setup.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_web/mail_web.dart';

/// Microsoft's settings with a client id, as a release build would have.
const _microsoft = OAuthProvider(
  id: 'microsoft',
  name: 'Microsoft',
  authorizationUrl: 'https://login.example.com/authorize',
  tokenUrl: 'https://login.example.com/token',
  scopes: ['IMAP', 'SMTP', 'offline_access'],
  clientId: 'test-client',
  imapHost: 'outlook.office365.com',
  smtpHost: 'smtp-mail.outlook.com',
);

final _account = Account(
  id: const AccountId(7),
  email: 'me@outlook.com',
  username: 'me@outlook.com',
  imap: ServerSettings(
    host: 'outlook.office365.com',
    port: 993,
    security: ConnectionSecurity.implicitTls,
  ),
  smtp: ServerSettings(
    host: 'smtp-mail.outlook.com',
    port: 587,
    security: ConnectionSecurity.startTls,
  ),
  sortOrder: 0,
  createdAt: DateTime.utc(2026),
  oauthProvider: 'microsoft',
);

final class _Secrets implements SecretStore {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<void> delete(String key) async => values.remove(key);
}

/// The flow with a stand-in browser, verifier and store.
final class _Flow {
  _Flow({
    this.signInError,
    this.verifyResult = const VerificationResult.success(),
    bool configured = true,
    this.answer,
  }) : provider = configured ? _microsoft : OAuthProvider.microsoft;

  final OAuthProvider provider;
  final OAuthException? signInError;

  /// When set, the browser answers only once this completes.
  final Completer<OAuthTokens>? answer;
  var cancelled = 0;
  final VerificationResult verifyResult;
  final signedIn = <String>[];
  final verifiedWith = <String>[];
  final saved = <(DiscoveredSettings, OAuthTokens, String?)>[];

  late final controller = SetupController(
    discover: (email, {askMozillaConsent, onStep}) async =>
        throw StateError('no discovery for Outlook'),
    verify: (settings, password) async =>
        throw StateError('no password check for Outlook'),
    save: (settings, password, {displayName}) async =>
        throw StateError('no password save'),
    providerFor: (email) =>
        email.trim().toLowerCase().endsWith('@outlook.com') ? provider : null,
    oauthSignIn: (provider, email) async {
      signedIn.add(email);
      if (signInError case final e?) throw e;
      if (answer case final answer?) return answer.future;
      return OAuthTokens(
        accessToken: 'AT',
        refreshToken: 'RT',
        expiresAt: DateTime.utc(2030),
      );
    },
    cancelOAuthSignIn: () => cancelled++,
    verifyOAuth: (settings, token) async {
      verifiedWith.add(token);
      return verifyResult;
    },
    saveOAuth: (settings, provider, tokens, {displayName}) async {
      saved.add((settings, tokens, displayName));
      return _account;
    },
  );
}

void main() {
  test('a browser sign-in trims the email and name', () async {
    final flow = _Flow();
    await flow.controller.signInWith(
      flow.provider,
      email: ' me@outlook.com ',
      displayName: ' Robin ',
    );
    expect(flow.signedIn, ['me@outlook.com']);
    expect(flow.controller.email, 'me@outlook.com');
    expect(flow.saved.single.$3, 'Robin');
    await flow.controller.signInWith(
      flow.provider,
      email: 'me@outlook.com',
      displayName: '  ',
    );
    expect(flow.saved.last.$3, isNull);
  });

  group('setup with Outlook', () {
    Future<void> show(WidgetTester tester, _Flow flow) async {
      await tester.pumpWidget(
        MaterialApp(
          home: SetupPage(controller: flow.controller, onDone: (_) {}),
        ),
      );
      await tester.pump();
    }

    testWidgets('an Outlook address needs no password: the browser signs in', (
      tester,
    ) async {
      final flow = _Flow();
      await show(tester, flow);
      expect(find.widgetWithText(TextFormField, 'Password'), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Email address'),
        'me@outlook.com',
      );
      await tester.pump();
      expect(find.widgetWithText(TextFormField, 'Password'), findsNothing);
      expect(find.textContaining('never sees your password'), findsOneWidget);
      await tester.ensureVisible(find.text('Continue with Microsoft'));
      await tester.tap(find.text('Continue with Microsoft'));
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      expect(flow.signedIn, ['me@outlook.com']);
      expect(flow.verifiedWith, ['AT']);
      final (settings, tokens, _) = flow.saved.single;
      expect(settings.imap.host, 'outlook.office365.com');
      expect(settings.imap.port, 993);
      expect(settings.smtp.port, 587);
      expect(settings.smtp.security, ConnectionSecurity.startTls);
      expect(tokens.refreshToken, 'RT');
      expect(flow.controller.state, isA<SetupDone>());
    });

    testWidgets('without a client id in the build, it says so and waits', (
      tester,
    ) async {
      final flow = _Flow(configured: false);
      await show(tester, flow);
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Email address'),
        'me@outlook.com',
      );
      await tester.pump();
      expect(find.textContaining('can\'t do yet'), findsOneWidget);
      final button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Continue with Microsoft'),
      );
      expect(button.onPressed, isNull);
      expect(flow.signedIn, isEmpty);
    });

    Future<void> waitForBrowser(WidgetTester tester) async {
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Email address'),
        'me@outlook.com',
      );
      await tester.pump();
      await tester.ensureVisible(find.text('Continue with Microsoft'));
      await tester.tap(find.text('Continue with Microsoft'));
      // The spinner never settles while the browser is open.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('in your browser'), findsOneWidget);
    }

    Future<void> answerLate(WidgetTester tester, _Flow flow) async {
      flow.answer!.complete(
        OAuthTokens(
          accessToken: 'AT',
          refreshToken: 'RT',
          expiresAt: DateTime.utc(2030),
        ),
      );
      await tester.pumpAndSettle();
      expect(flow.controller.state, isA<EnteringCredentials>());
      expect(flow.verifiedWith, isEmpty);
      expect(flow.saved, isEmpty);
    }

    testWidgets('Cancel while the browser is open steps back at once', (
      tester,
    ) async {
      final flow = _Flow(answer: Completer());
      await show(tester, flow);
      await waitForBrowser(tester);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      final state = flow.controller.state;
      expect(state, isA<EnteringCredentials>());
      expect((state as EnteringCredentials).error, isNull);
      expect(flow.cancelled, 1);
      expect(find.text('Continue with Microsoft'), findsOneWidget);
      await answerLate(tester, flow);
    });

    testWidgets('Back while the browser is open cancels the sign-in', (
      tester,
    ) async {
      final flow = _Flow(answer: Completer());
      await show(tester, flow);
      await waitForBrowser(tester);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(flow.controller.state, isA<EnteringCredentials>());
      expect(flow.cancelled, 1);
      await answerLate(tester, flow);
    });

    testWidgets('a cancelled sign-in returns to the start, saving nothing', (
      tester,
    ) async {
      final flow = _Flow(
        signInError: const OAuthException(
          OAuthProblem.cancelled,
          'access_denied',
        ),
      );
      await show(tester, flow);
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Email address'),
        'me@outlook.com',
      );
      await tester.pump();
      await tester.ensureVisible(find.text('Continue with Microsoft'));
      await tester.tap(find.text('Continue with Microsoft'));
      await tester.pumpAndSettle();
      expect(find.text('Sign-in was cancelled.'), findsOneWidget);
      expect(flow.saved, isEmpty);
    });

    testWidgets(
      'without a built-in client: the user\'s own Microsoft client ID',
      (tester) async {
        final secrets = _Secrets();
        final own = OwnOAuthClients(secrets);
        final signedIn = <OAuthProvider>[];
        final saved = <OAuthTokens>[];
        final controller = SetupController(
          discover: (email, {askMozillaConsent, onStep}) async =>
              throw StateError('no discovery for Outlook'),
          verify: (settings, password) async => throw StateError('no password'),
          save: (settings, password, {displayName}) async =>
              throw StateError('no password save'),
          providerFor: (email) =>
              email.endsWith('@outlook.com') ? OAuthProvider.microsoft : null,
          oauthSignIn: (provider, email) async {
            signedIn.add(provider);
            return OAuthTokens(
              accessToken: 'AT',
              refreshToken: 'RT',
              expiresAt: DateTime.utc(2030),
            );
          },
          verifyOAuth: (settings, token) async =>
              const VerificationResult.success(),
          saveOAuth: (settings, provider, tokens, {displayName}) async {
            saved.add(tokens);
            return _account;
          },
          ownClient: own.read,
          saveOwnClient: own.save,
        );
        await tester.pumpWidget(
          MaterialApp(
            home: SetupPage(controller: controller, onDone: (_) {}),
          ),
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Email address'),
          'me@outlook.com',
        );
        await tester.pump();
        expect(find.textContaining('can\'t do yet'), findsNothing);
        expect(
          find.textContaining('your own free app registration'),
          findsOneWidget,
        );
        await tester.ensureVisible(find.text('Continue with Microsoft'));
        await tester.tap(find.text('Continue with Microsoft'));
        await tester.pumpAndSettle();
        expect(find.text('Your own Microsoft client ID'), findsOneWidget);
        expect(find.textContaining('Microsoft Entra'), findsWidgets);
        expect(find.widgetWithText(TextField, 'Client secret'), findsNothing);

        final field = find.widgetWithText(TextField, 'Application (client) ID');
        await tester.enterText(field, 'not-a-guid');
        await tester.pump();
        await tester.ensureVisible(find.text('Continue with Microsoft'));
        await tester.tap(find.text('Continue with Microsoft'));
        await tester.pumpAndSettle();
        expect(find.textContaining('looks like 00000000-'), findsOneWidget);
        // Continue stays off until it is one.
        expect(
          tester
              .widget<FilledButton>(
                find.widgetWithText(FilledButton, 'Continue with Microsoft'),
              )
              .onPressed,
          isNull,
        );
        expect(signedIn, isEmpty);

        const id = '0b1c2d3e-4f50-6172-8394-a5b6c7d8e9f0';
        await tester.enterText(field, id);
        await tester.pump();
        await tester.ensureVisible(find.text('Continue with Microsoft'));
        await tester.tap(find.text('Continue with Microsoft'));
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(signedIn.single.clientId, id);
        expect(signedIn.single.clientSecret, isEmpty);
        expect(saved.single.registration!.clientId, id);
        expect((await own.read('microsoft'))!.clientId, id);
        expect(controller.state, isA<SetupDone>());
      },
    );

    test('a refused mail login is explained, nothing saved', () async {
      final flow = _Flow(
        verifyResult: const VerificationResult.failure(
          ServerRole.imap,
          VerificationProblem.credentials,
          'no',
        ),
      );
      await flow.controller.signInWith(_microsoft, email: 'me@outlook.com');
      expect(
        (flow.controller.state as EnteringCredentials).error,
        contains('didn\'t accept'),
      );
      expect(flow.saved, isEmpty);
    });

    test(
      'a Microsoft 365 domain (by its MX records) signs in, no password',
      () async {
        final signedIn = <(OAuthProvider, String)>[];
        final saved = <DiscoveredSettings>[];
        final controller = SetupController(
          discover: (email, {askMozillaConsent, onStep}) async =>
              const DiscoveryResult(null, host: MailHost.microsoft365),
          verify: (settings, password) async =>
              throw StateError('no password check'),
          save: (settings, password, {displayName}) async =>
              throw StateError('no password save'),
          hostedProvider: (host) =>
              host == MailHost.microsoft365 ? _microsoft : null,
          oauthSignIn: (provider, email) async {
            signedIn.add((provider, email));
            return OAuthTokens(
              accessToken: 'AT',
              refreshToken: 'RT',
              expiresAt: DateTime.utc(2030),
            );
          },
          verifyOAuth: (settings, token) async =>
              const VerificationResult.success(),
          saveOAuth: (settings, provider, tokens, {displayName}) async {
            saved.add(settings);
            return _account;
          },
        );
        await controller.start(
          email: 'ana@contoso.example',
          password: 'typed anyway',
          askMozillaConsent: (_) async => false,
        );
        expect(signedIn.single.$2, 'ana@contoso.example');
        expect(saved.single.imap.host, 'outlook.office365.com');
        expect(saved.single.username, 'ana@contoso.example');
        expect(controller.state, isA<SetupDone>());
      },
    );

    test('other addresses keep the password flow', () {
      expect(SetupController.defaultProviderFor('me@foglane.cc'), isNull);
      expect(
        SetupController.defaultProviderFor('Me@Hotmail.com'),
        same(OAuthProvider.microsoft),
      );
    });
  });

  group('setup with Google', () {
    late _Secrets secrets;
    late List<(OAuthProvider, String)> signedIn;
    late List<(DiscoveredSettings, OAuthProvider, OAuthTokens)> saved;
    setUp(() {
      secrets = _Secrets();
      signedIn = [];
      saved = [];
    });

    SetupController controller({OAuthProvider google = OAuthProvider.google}) {
      final own = OwnOAuthClients(secrets);
      return SetupController(
        discover: (email, {askMozillaConsent, onStep}) async =>
            DiscoveryResult(KnownProvider.gmail.settingsFor(email)),
        verify: (settings, password) async =>
            const VerificationResult.success(),
        save: (settings, password, {displayName}) async =>
            throw StateError('no password save'),
        optionalProviderFor: (email) =>
            email.endsWith('@gmail.com') ? google : null,
        // A tester build (CITUSMAIL_GOOGLE_SIGN_IN=true).
        googleSignIn: true,
        oauthSignIn: (provider, email) async {
          signedIn.add((provider, email));
          return OAuthTokens(
            accessToken: 'AT',
            refreshToken: 'RT',
            expiresAt: DateTime.utc(2030),
          );
        },
        verifyOAuth: (settings, token) async =>
            const VerificationResult.success(),
        saveOAuth: (settings, provider, tokens, {displayName}) async {
          saved.add((settings, provider, tokens));
          return _account;
        },
        ownClient: own.read,
        saveOwnClient: own.save,
      );
    }

    Future<void> show(WidgetTester tester, SetupController c) async {
      await tester.pumpWidget(
        MaterialApp(
          home: SetupPage(controller: c, onDone: (_) {}),
        ),
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Email address'),
        'me@gmail.com',
      );
      await tester.pump();
    }

    Future<void> tapText(WidgetTester tester, String text) async {
      await tester.pump();
      await tester.ensureVisible(find.text(text));
      await tester.tap(find.text(text));
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    testWidgets('without a built-in client: the user\'s own, then sign-in', (
      tester,
    ) async {
      final c = controller();
      await show(tester, c);
      // The app password guide stays the main way; Google is offered too.
      expect(find.byKey(const Key('gmail-hint')), findsOneWidget);
      expect(find.text('Continue'), findsOneWidget);
      expect(find.text('Use your own Google client ID'), findsOneWidget);
      await tapText(tester, 'Sign in with Google (testers)');
      expect(c.state, isA<EnteringOwnClient>());
      expect(find.text('Your own Google client ID'), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextField, 'Client ID'),
        'not-a-google-id',
      );
      await tapText(tester, 'Continue with Google');
      expect(find.textContaining('googleusercontent.com'), findsWidgets);
      expect(signedIn, isEmpty);

      await tester.enterText(
        find.widgetWithText(TextField, 'Client ID'),
        '123-abc.apps.googleusercontent.com',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Client secret'),
        'GOCSPX-x1y2z3',
      );
      await tapText(tester, 'Continue with Google');
      expect(signedIn.single.$1.clientId, '123-abc.apps.googleusercontent.com');
      expect(signedIn.single.$1.clientSecret, 'GOCSPX-x1y2z3');
      expect(signedIn.single.$2, 'me@gmail.com');
      expect(
        (await OwnOAuthClients(secrets).read('google'))!.clientId,
        '123-abc.apps.googleusercontent.com',
      );
      final (settings, provider, tokens) = saved.single;
      expect(provider.id, 'google');
      expect(settings.imap.host, 'imap.gmail.com');
      expect(settings.smtp.host, 'smtp.gmail.com');
      expect(settings.smtp.port, 587);
      expect(settings.smtp.security, ConnectionSecurity.startTls);
      expect(
        tokens.registration!.clientId,
        '123-abc.apps.googleusercontent.com',
        reason: 'renewals need the same client',
      );
      expect(c.state, isA<SetupDone>());
    });

    test('a saved own client is used straight away', () async {
      await OwnOAuthClients(secrets).save(
        'google',
        OAuthRegistration('123-abc.apps.googleusercontent.com', 'GOCSPX-x'),
      );
      final c = controller();
      await c.signInWithAny(OAuthProvider.google, email: 'me@gmail.com');
      expect(signedIn.single.$1.clientId, '123-abc.apps.googleusercontent.com');
      expect(c.state, isA<SetupDone>());
    });

    testWidgets('with a built-in client: signs in, no client ID asked', (
      tester,
    ) async {
      final builtIn = OAuthProvider.google.withClientId(
        '999-built.apps.googleusercontent.com',
        clientSecret: 'GOCSPX-built',
      );
      final c = controller(google: builtIn);
      await show(tester, c);
      expect(find.text('Use your own Google client ID'), findsNothing);
      await tapText(tester, 'Sign in with Google (testers)');
      expect(
        signedIn.single.$1.clientId,
        '999-built.apps.googleusercontent.com',
      );
      expect(c.state, isA<SetupDone>());
    });

    testWidgets('other addresses are not offered Google', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: SetupPage(controller: controller(), onDone: (_) {}),
        ),
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Email address'),
        'me@foglane.cc',
      );
      await tester.pump();
      expect(find.byKey(const Key('optional-sign-in')), findsNothing);
    });
  });

  group('KeychainCredentials for OAuth accounts', () {
    late ServerSocket server;
    late List<Map<String, String>> requests;
    String reply = '{}';
    int status = 200;

    setUp(() async {
      requests = [];
      server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((client) {
        final got = BytesBuilder();
        client.listen((data) {
          got.add(data);
          final text = latin1.decode(got.toBytes());
          final end = text.indexOf('\r\n\r\n');
          if (end < 0) return;
          final length = int.parse(
            RegExp(r'Content-Length: (\d+)').firstMatch(text)!.group(1)!,
          );
          if (text.length < end + 4 + length) return;
          requests.add(Uri.splitQueryString(text.substring(end + 4)));
          final body = utf8.encode(reply);
          client
            ..add(
              latin1.encode(
                'HTTP/1.1 $status X\r\nContent-Length: ${body.length}\r\n\r\n',
              ),
            )
            ..add(body)
            ..close();
        });
      });
    });
    tearDown(() => server.close());

    KeychainCredentials credentials(_Secrets secrets) => KeychainCredentials(
      secrets,
      tokens: TokenClient(
        WebClient(
          resolver: (_) async => [InternetAddress('93.184.216.34')],
          connector: (host, address, port, timeout) => MailSocket.connect(
            ServerEndpoint(
              host,
              server.port,
              ConnectionSecurity.startTls,
              connectAddress: '127.0.0.1',
            ),
          ),
        ),
      ),
    );

    test('a fresh token is used as it is', () async {
      final secrets = _Secrets()
        ..values[_account.keychainKey] = OAuthTokens(
          accessToken: 'AT-1',
          refreshToken: 'RT-1',
          expiresAt: DateTime.now().toUtc().add(const Duration(hours: 1)),
        ).toJson();
      expect(await credentials(secrets).passwordFor(_account), 'AT-1');
      expect(requests, isEmpty);
    });

    test('an expiring token is renewed once, and kept', () async {
      reply = jsonEncode({
        'access_token': 'AT-2',
        'refresh_token': 'RT-2',
        'expires_in': 3600,
      });
      final secrets = _Secrets()
        ..values[_account.keychainKey] = OAuthTokens(
          accessToken: 'AT-1',
          refreshToken: 'RT-1',
          expiresAt: DateTime.now().toUtc().add(const Duration(minutes: 1)),
        ).toJson();
      final c = credentials(secrets);
      final both = await Future.wait([
        c.passwordFor(_account),
        c.passwordFor(_account),
      ]);
      expect(both, ['AT-2', 'AT-2']);
      expect(requests, hasLength(1), reason: 'one renewal for both');
      expect(requests.single['refresh_token'], 'RT-1');
      final kept = OAuthTokens.fromJson(secrets.values[_account.keychainKey])!;
      expect((kept.accessToken, kept.refreshToken), ('AT-2', 'RT-2'));
    });

    test(
      'Google tokens from an own client are renewed with that client',
      () async {
        reply = jsonEncode({'access_token': 'AT-2', 'expires_in': 3600});
        final own = OAuthRegistration(
          '123-abc.apps.googleusercontent.com',
          'GOCSPX-x1y2z3',
        );
        final google = Account(
          id: const AccountId(8),
          email: 'me@gmail.com',
          username: 'me@gmail.com',
          imap: ServerSettings(
            host: 'imap.gmail.com',
            port: 993,
            security: ConnectionSecurity.implicitTls,
          ),
          smtp: ServerSettings(
            host: 'smtp.gmail.com',
            port: 587,
            security: ConnectionSecurity.startTls,
          ),
          sortOrder: 1,
          createdAt: DateTime.utc(2026),
          oauthProvider: 'google',
        );
        final secrets = _Secrets()
          ..values[google.keychainKey] = OAuthTokens(
            accessToken: 'AT-1',
            refreshToken: 'RT-1',
            expiresAt: DateTime.utc(2020),
          ).issuedTo(own).toJson();
        expect(await credentials(secrets).passwordFor(google), 'AT-2');
        expect(requests.single['client_id'], own.clientId);
        expect(requests.single['client_secret'], own.clientSecret);
        final kept = OAuthTokens.fromJson(secrets.values[google.keychainKey])!;
        expect(kept.refreshToken, 'RT-1', reason: 'Google sends no new one');
        expect(
          kept.registration!.clientId,
          own.clientId,
          reason: 'still known',
        );
      },
    );

    for (final provider in OAuthProvider.all) {
      Account on({String? imapHost, String? smtpHost}) => Account(
        id: const AccountId(9),
        email: 'me@${provider.id}.example',
        username: 'me@${provider.id}.example',
        imap: ServerSettings(
          host: imapHost ?? provider.imapHost,
          port: 993,
          security: ConnectionSecurity.implicitTls,
        ),
        smtp: ServerSettings(
          host: smtpHost ?? provider.smtpHost,
          port: provider.smtpPort,
          security: ConnectionSecurity.startTls,
        ),
        sortOrder: 0,
        createdAt: DateTime.utc(2026),
        oauthProvider: provider.id,
      );
      _Secrets saved(Account account, {required Duration left}) => _Secrets()
        ..values[account.keychainKey] = OAuthTokens(
          accessToken: 'AT-1',
          refreshToken: 'RT-1',
          expiresAt: DateTime.now().toUtc().add(left),
        ).toJson();

      test('${provider.name}: its own servers get the token', () async {
        final account = on();
        final secrets = saved(account, left: const Duration(hours: 1));
        expect(await credentials(secrets).passwordFor(account), 'AT-1');
      });

      for (final (which, account) in [
        ('incoming', on(imapHost: 'imap.other.example')),
        ('outgoing', on(smtpHost: 'smtp.other.example')),
      ]) {
        for (final (state, left) in [
          ('a fresh', const Duration(hours: 1)),
          ('an expired', -const Duration(hours: 1)),
        ]) {
          test('${provider.name}: $state token is refused to an account saved '
              'with another $which server', () async {
            reply = jsonEncode({'access_token': 'AT-2', 'expires_in': 3600});
            final secrets = saved(account, left: left);
            final kept = {...secrets.values};
            await expectLater(
              credentials(secrets).passwordFor(account),
              throwsA(
                isA<ImapAuthenticationException>().having(
                  (e) => e.toString(),
                  'text',
                  allOf(
                    isNot(contains(account.email)),
                    isNot(contains('other.example')),
                    isNot(contains('AT-')),
                    isNot(contains('RT-')),
                  ),
                ),
              ),
            );
            expect(requests, isEmpty, reason: 'not renewed either');
            expect(secrets.values, kept);
          });
        }
      }

      test('${provider.name}: a renewal under way for its own servers is not '
          'shared with other ones', () async {
        reply = jsonEncode({'access_token': 'AT-2', 'expires_in': 3600});
        status = 200;
        final account = on();
        final c = credentials(saved(account, left: const Duration(minutes: 1)));
        final own = c.passwordFor(account);
        await expectLater(
          c.passwordFor(on(imapHost: 'imap.other.example')),
          throwsA(isA<ImapAuthenticationException>()),
        );
        expect(await own, 'AT-2');
      });
    }

    test('a revoked sign-in asks to sign in again', () async {
      status = 400;
      reply = jsonEncode({'error': 'invalid_grant'});
      final secrets = _Secrets()
        ..values[_account.keychainKey] = OAuthTokens(
          accessToken: 'AT-1',
          refreshToken: 'RT-1',
          expiresAt: DateTime.utc(2020),
        ).toJson();
      await expectLater(
        credentials(secrets).passwordFor(_account),
        throwsA(isA<ImapAuthenticationException>()),
      );
      expect(
        credentials(_Secrets()).passwordFor(_account),
        throwsA(isA<ImapAuthenticationException>()),
        reason: 'no tokens stored',
      );
    });
  });
}
