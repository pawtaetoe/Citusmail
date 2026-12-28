// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:citusmail/src/core/theme/citusmail_theme.dart';
import 'package:citusmail/src/features/accounts/state/cancellable_sign_in.dart';
import 'package:citusmail/src/features/accounts/state/gmail_guide.dart';
import 'package:citusmail/src/features/accounts/state/reconnect.dart';
import 'package:citusmail/src/features/accounts/ui/gmail_reconnect_page.dart';
import 'package:citusmail/src/features/accounts/ui/reconnect_dialog.dart';
import 'package:citusmail/src/features/inbox/state/mail_controller.dart';
import 'package:citusmail/src/features/inbox/ui/mail_shell.dart';
import 'package:citusmail/src/features/reader/state/reader_controller.dart';
import 'package:citusmail/src/features/reader/ui/reader_pane.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_oauth/mail_oauth.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_setup/mail_setup.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_sync/mail_sync.dart';

import 'support/test_app.dart';

Account _account({
  String email = 'me@gmail.com',
  String imapHost = 'imap.gmail.com',
  String smtpHost = 'smtp.gmail.com',
  String? oauthProvider,
}) => Account(
  id: const AccountId(3),
  email: email,
  username: email,
  imap: ServerSettings(
    host: imapHost,
    port: 993,
    security: ConnectionSecurity.implicitTls,
  ),
  smtp: ServerSettings(
    host: smtpHost,
    port: 587,
    security: ConnectionSecurity.startTls,
  ),
  sortOrder: 0,
  createdAt: DateTime.utc(2026),
  oauthProvider: oauthProvider,
);

/// A reconnector over stand-ins that records what it was asked to do.
final class _Fake {
  _Fake({
    this.verifyResult = const VerificationResult.success(),
    this.signInError,
    this.own,
    this.googleSignIn = true,
  });

  /// A tester build (Google sign-in on), unless said otherwise.
  final bool googleSignIn;
  final movedToPassword = <(AccountId, String)>[];

  VerificationResult verifyResult;
  OAuthException? signInError;
  OAuthRegistration? own;
  final secrets = <String, String>{};
  final verified = <String>[];
  final signedInWith = <OAuthProvider>[];
  final saved = <(AccountId, String)>[];

  /// When set, the browser answers only when the test completes it.
  Completer<OAuthTokens>? browser;

  /// When set, a password check answers only when the test completes it.
  Completer<VerificationResult>? pendingVerify;
  var browserStopped = 0;

  late final reconnector = Reconnector(
    googleSignIn: googleSignIn,
    verify: (settings, password) async {
      verified.add(password);
      return await pendingVerify?.future ?? verifyResult;
    },
    verifyOAuth: (settings, token) async {
      verified.add(token);
      return verifyResult;
    },
    oauthSignIn: (provider, email) async {
      signedInWith.add(provider);
      if (signInError case final e?) throw e;
      if (browser case final b?) return b.future;
      return OAuthTokens(
        accessToken: 'AT-new',
        refreshToken: 'RT-new',
        expiresAt: DateTime.utc(2030),
      );
    },
    cancelOAuthSignIn: () => browserStopped++,
    readSecret: (key) async => secrets[key],
    save: (account, secret) async => saved.add((account.id, secret)),
    ownClient: (id) async => own,
    useAppPassword: (account, password) async =>
        movedToPassword.add((account.id, password)),
  );
}

void main() {
  const refused = VerificationResult.failure(
    ServerRole.imap,
    VerificationProblem.credentials,
    'no',
  );

  group('new password', () {
    test('checked first; a refused one is explained and not saved', () async {
      final f = _Fake(verifyResult: refused);
      final error = await f.reconnector.usePassword(_account(), 'wrong');
      expect(error, contains('didn\'t accept the app password'));
      expect(f.saved, isEmpty);
      expect(
        await f.reconnector.usePassword(_account(), ''),
        'Enter the password.',
      );
    });

    test('a Gmail app password loses its spaces, then is saved', () async {
      final f = _Fake();
      expect(
        await f.reconnector.usePassword(_account(), 'abcd efgh ijkl mnop'),
        isNull,
      );
      expect(f.verified, ['abcdefghijklmnop']);
      expect(f.saved, [(3, 'abcdefghijklmnop')]);
    });
  });

  group('signing in again', () {
    final own = OAuthRegistration(
      '123-abc.apps.googleusercontent.com',
      'GOCSPX-x1y2z3',
    );

    test('uses the client that signed the account in, and keeps it', () async {
      final account = _account(oauthProvider: 'google');
      final f = _Fake()
        ..secrets[account.keychainKey] = OAuthTokens(
          accessToken: 'AT-old',
          expiresAt: DateTime.utc(2020),
        ).issuedTo(own).toJson();
      expect(await f.reconnector.signInAgain(account), isNull);
      expect(f.signedInWith.single.clientId, own.clientId);
      expect(f.verified, ['AT-new']);
      final (id, json) = f.saved.single;
      expect(id, 3);
      final tokens = OAuthTokens.fromJson(json)!;
      expect(tokens.refreshToken, 'RT-new');
      expect(tokens.registration!.clientId, own.clientId);
    });

    test('with no earlier tokens: the user\'s own client', () async {
      final account = _account(oauthProvider: 'google');
      final f = _Fake(own: own);
      expect(await f.reconnector.signInAgain(account), isNull);
      expect(f.signedInWith.single.clientSecret, own.clientSecret);
    });

    for (final provider in OAuthProvider.all) {
      Account on({String? imapHost, String? smtpHost}) => Account(
        id: const AccountId(3),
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

      test('${provider.name} signs in again on its own servers', () async {
        final f = _Fake(own: OAuthRegistration('own-client'));
        expect(await f.reconnector.signInAgain(on()), isNull);
        expect(f.verified, ['AT-new']);
        expect(f.saved, hasLength(1));
      });

      for (final (which, account) in [
        ('incoming', on(imapHost: 'imap.other.example')),
        ('outgoing', on(smtpHost: 'smtp.other.example')),
      ]) {
        test('${provider.name}: a signed-in account with another $which '
            'server opens no browser', () async {
          expect(account.needsSignIn, isFalse);
          final f = _Fake(own: OAuthRegistration('own-client'));
          expect(
            await f.reconnector.signInAgain(account),
            startsWith(
              '${which == 'incoming' ? 'imap' : 'smtp'}.other.example isn\'t a '
              '${provider.name} mail server',
            ),
          );
          expect(f.signedInWith, isEmpty);
          expect(f.verified, isEmpty);
          expect(f.saved, isEmpty);
        });
      }
    }

    test('no client at all: says so, opens no browser', () async {
      final f = _Fake();
      final error = await f.reconnector.signInAgain(
        _account(oauthProvider: 'google'),
      );
      expect(error, contains('can\'t sign in'));
      expect(f.signedInWith, isEmpty);
    });

    test('cancelled, or signed in as someone else: nothing saved', () async {
      final account = _account(oauthProvider: 'google');
      final cancelled = _Fake(
        own: own,
        signInError: const OAuthException(OAuthProblem.cancelled, 'x'),
      );
      expect(
        await cancelled.reconnector.signInAgain(account),
        'Sign-in was cancelled.',
      );
      expect(cancelled.saved, isEmpty);

      final other = _Fake(own: own, verifyResult: refused);
      expect(
        await other.reconnector.signInAgain(account),
        contains('signed in as me@gmail.com'),
      );
      expect(other.saved, isEmpty);
    });

    test('stopped while the browser is open: the browser\'s late answer '
        'is ignored, nothing saved', () async {
      final f = _Fake(own: own)..browser = Completer();
      final signingIn = f.reconnector.signInAgain(
        _account(oauthProvider: 'google'),
      );
      await Future<void>.delayed(Duration.zero);
      f.reconnector.cancelSignIn();
      expect(f.browserStopped, 1);
      f.browser!.complete(
        OAuthTokens(accessToken: 'AT-late', expiresAt: DateTime.utc(2030)),
      );
      await expectLater(signingIn, throwsA(isA<SignInCancelled>()));
      expect(f.verified, isEmpty);
      expect(f.saved, isEmpty);
    });

    for (final (how, stop) in [
      ('Cancel', (WidgetTester tester) => tester.tap(find.text('Cancel'))),
      ('Back', (WidgetTester tester) => tester.binding.handlePopRoute()),
    ]) {
      testWidgets('$how while the browser is open stops the sign-in and '
          'stays in the dialog', (tester) async {
        final f = _Fake(own: own)..browser = Completer();
        bool? fixed;
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: _OpenButton(
                  onPressed: () async => fixed = await ReconnectDialog.show(
                    context,
                    _account(oauthProvider: 'google'),
                    f.reconnector,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Continue with Google'));
        await tester.pump();
        expect(
          find.text('Waiting for the sign-in in your browser…'),
          findsOneWidget,
        );

        await stop(tester);
        await tester.pump();
        expect(f.browserStopped, 1);
        expect(find.text('Sign in again'), findsOneWidget);
        expect(
          find.text('Waiting for the sign-in in your browser…'),
          findsNothing,
        );
        f.browser!.complete(
          OAuthTokens(accessToken: 'AT-late', expiresAt: DateTime.utc(2030)),
        );
        await tester.pumpAndSettle();
        expect(f.saved, isEmpty);
        expect(fixed, isNull, reason: 'still open');

        // Signing in again works, and closes it.
        f.browser = null;
        await tester.tap(find.text('Continue with Google'));
        await tester.pumpAndSettle();
        expect(f.saved, hasLength(1));
        expect(fixed, isTrue);
      });
    }

    test('the account\'s own settings are what gets checked', () {
      final settings = Reconnector.settingsOf(
        _account(email: 'me@foglane.cc', imapHost: 'foglane.cc'),
      );
      expect(settings.imap.host, 'foglane.cc');
      expect(settings.smtp.port, 587);
      expect(settings.smtp.security, ConnectionSecurity.startTls);
      expect(settings.needsConfirmation, isFalse);
    });
  });

  group('a Google account where this build has no Google sign-in', () {
    final google = _account(oauthProvider: 'google');

    test('needs the app password guide; the browser never opens', () async {
      final f = _Fake(googleSignIn: false);
      expect(f.reconnector.needsAppPasswordGuide(google), isTrue);
      expect(
        f.reconnector.needsAppPasswordGuide(
          _account(oauthProvider: 'microsoft'),
        ),
        isFalse,
        reason: 'Microsoft is not affected',
      );
      expect(f.reconnector.needsAppPasswordGuide(_account()), isFalse);
      expect(
        await f.reconnector.signInAgain(google),
        contains('isn\'t available in this version'),
      );
      expect(f.signedInWith, isEmpty);
      // Tester builds keep signing in with Google.
      expect(_Fake().reconnector.needsAppPasswordGuide(google), isFalse);
    });

    test('an app password is checked, then replaces the sign-in', () async {
      final f = _Fake(googleSignIn: false, verifyResult: refused);
      final refusedResult = await f.reconnector.checkAppPassword(
        google,
        'abcdefghijklmnop',
      );
      expect(refusedResult.problem, VerificationProblem.credentials);

      f.verifyResult = const VerificationResult.success();
      final result = await f.reconnector.checkAppPassword(
        google,
        'abcdefghijklmnop',
      );
      expect(result.succeeded, isTrue);
      expect(f.verified.last, 'abcdefghijklmnop');
      expect(f.movedToPassword, isEmpty, reason: 'checking saves nothing');

      await f.reconnector.saveAppPassword(google, 'abcdefghijklmnop');
      expect(f.movedToPassword, [(google.id, 'abcdefghijklmnop')]);
      expect(f.saved, isEmpty);
    });

    testWidgets('the dialog explains, and the guide reconnects', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(780, 1688);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final f = _Fake(googleSignIn: false);
      bool? fixed;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: _OpenButton(
                onPressed: () async => fixed = await ReconnectDialog.show(
                  context,
                  google,
                  f.reconnector,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Google sign-in isn\'t available in this version'),
        findsOneWidget,
      );
      await tester.tap(find.text('Reconnect with an app password'));
      await tester.pumpAndSettle();
      expect(find.text('Reconnect Gmail'), findsOneWidget);
      expect(find.text(GmailGuideText.introTitle), findsOneWidget);
      expect(
        find.textContaining('Gmail now connects with an app password'),
        findsOneWidget,
      );
      expect(find.text('me@gmail.com'), findsOneWidget);

      await tester.tap(find.text('I already have an app password'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('gmail-code')),
        'abcd efgh ijkl mnop',
      );
      await tester.pump();
      await tester.tap(find.text('Connect'));
      await tester.pumpAndSettle();
      expect(f.movedToPassword, [(google.id, 'abcdefghijklmnop')]);
      expect(fixed, isTrue);
      expect(find.text('Reconnect Gmail'), findsNothing);
    });

    for (final (how, stop, page)
        in <(String, Future<void> Function(WidgetTester), Matcher)>[
          ('Cancel', (t) => t.tap(find.text('Cancel')), findsOneWidget),
          (
            'the system Back',
            (t) => t.binding.handlePopRoute(),
            findsOneWidget,
          ),
          (
            'closing the page',
            (t) => t.tap(find.byTooltip('Cancel')),
            findsNothing,
          ),
        ]) {
      testWidgets('$how during the guide\'s check keeps the old sign-in', (
        tester,
      ) async {
        final f = _Fake(googleSignIn: false);
        final check = f.pendingVerify = Completer<VerificationResult>();
        bool? fixed;
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => _OpenButton(
                onPressed: () async => fixed = await GmailReconnectPage.show(
                  context,
                  google,
                  f.reconnector,
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('I already have an app password'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('gmail-code')),
          'abcd efgh ijkl mnop',
        );
        await tester.pump();
        await tester.ensureVisible(find.text('Connect'));
        await tester.tap(find.text('Connect'));
        await tester.pump();
        expect(find.text(GmailGuideText.checking), findsOneWidget);

        await stop(tester);
        await tester.pumpAndSettle();
        expect(find.text('Reconnect Gmail'), page);
        check.complete(const VerificationResult.success());
        await tester.pumpAndSettle();
        expect(f.movedToPassword, isEmpty);
        expect(f.saved, isEmpty);
        expect(fixed, isNot(true));
        expect(find.text('Reconnect Gmail'), page);
      });
    }

    for (final (which, account) in [
      (
        'incoming',
        _account(imapHost: 'imap.other.example', oauthProvider: 'google'),
      ),
      (
        'outgoing',
        _account(smtpHost: 'smtp.other.example', oauthProvider: 'google'),
      ),
    ]) {
      test('an app password goes to no other $which server', () async {
        final f = _Fake(googleSignIn: false);
        final result = await f.reconnector.checkAppPassword(
          account,
          'abcdefghijklmnop',
        );
        expect(result.succeeded, isFalse);
        expect(result.message, contains('isn\'t a Google mail server'));
        expect(f.verified, isEmpty);
        expect(f.movedToPassword, isEmpty);
        expect(f.saved, isEmpty);
      });
    }

    testWidgets('no app password is asked for another server', (tester) async {
      final f = _Fake(googleSignIn: false);
      await tester.pumpWidget(
        MaterialApp(
          home: ReconnectDialog(
            account: _account(
              imapHost: 'imap.other.example',
              oauthProvider: 'google',
            ),
            reconnector: f.reconnector,
          ),
        ),
      );
      expect(
        find.text(
          'imap.other.example isn\'t a Google mail server. '
          'Remove this account and add it again.',
        ),
        findsOneWidget,
      );
      expect(find.text('Reconnect with an app password'), findsNothing);
      expect(find.text('Close'), findsOneWidget);
    });

    test('the store and keychain move from tokens to the password', () async {
      final app = await TestApp.create();
      addTearDown(app.dispose);
      final services = app.services;
      final added = services.store.accounts.add(
        NewAccount(
          email: 'old@gmail.com',
          username: 'old@gmail.com',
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
          oauthProvider: 'google',
        ),
      );
      await services.secrets.write(added.keychainKey, '{"tokens":1}');
      await services.useAppPassword(added, 'abcdefghijklmnop');
      final now = services.store.accounts.byId(added.id)!;
      expect(now.usesOAuth, isFalse);
      expect(
        await services.secrets.read(added.keychainKey),
        'abcdefghijklmnop',
      );
      // Mail and settings stay: same account, same servers.
      expect(now.smtp.port, 587);
    });
  });

  group('in the mail screen', () {
    late TestApp app;
    setUp(() async => app = await TestApp.create());
    tearDown(() => app.dispose());

    /// Shows it; returns the passwords saved, once "right" is typed.
    Future<List<String>> show(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final save = <String>[];
      final reconnector = Reconnector(
        verify: (settings, password) async =>
            password == 'right' ? const VerificationResult.success() : refused,
        verifyOAuth: (settings, token) async => refused,
        oauthSignIn: (provider, email) async => throw StateError('no'),
        readSecret: (key) async => null,
        save: (account, secret) async => save.add(secret),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: CitusmailTheme.light(),
          home: MailShell(
            notifications: false,
            services: app.services,
            onAddAccount: () {},
            onAccountsChanged: () {},
            reconnector: reconnector,
          ),
        ),
      );
      await tester.pump();
      return save;
    }

    testWidgets('a message kept back by a refused password offers the fix, '
        'then opens', (tester) async {
      final save = await show(tester);
      final controller = tester
          .widget<ReaderPane>(find.byType(ReaderPane))
          .controller;
      final account = app.store.accounts.all().single;
      final inbox = app.store.mailboxes.inbox(account.id)!;
      final message = app.store.messages
          .list(MessageQuery(mailboxIds: [inbox.id]))
          .firstWhere((m) => m.subject == 'Hello there');
      controller.reader.value = ReaderController.notDownloaded(
        message,
        SyncFailureKind.authentication,
        account,
      );
      await tester.pumpAndSettle();
      expect(
        find.text(
          'The server didn\'t accept the password of alice@citusmail.test.',
        ),
        findsOneWidget,
      );
      expect(find.text('Try again'), findsOneWidget);

      await tester.tap(find.text('Update password'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'New password'),
        'right',
      );
      await tester.tap(find.text('Save'));
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      await tester.pumpAndSettle();
      expect(save, ['right']);
      expect(controller.reader.value, isA<ReaderReady>());
    });

    testWidgets('Update password from the account menu', (tester) async {
      final save = await show(tester);
      await tester.tap(find.byTooltip(RegExp('^Options for ')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Update password'));
      await tester.pumpAndSettle();
      expect(find.text('alice@citusmail.test'), findsWidgets);

      await tester.enterText(
        find.widgetWithText(TextField, 'New password'),
        'wrong',
      );
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.textContaining('didn\'t accept'), findsOneWidget);
      expect(save, isEmpty);

      await tester.enterText(
        find.widgetWithText(TextField, 'New password'),
        'right',
      );
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(save, ['right']);
      expect(
        find.text('Password updated for alice@citusmail.test'),
        findsOneWidget,
      );
    });
  });
}

/// A plain button that opens what the test needs.
class _OpenButton extends StatelessWidget {
  const _OpenButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) =>
      TextButton(onPressed: onPressed, child: const Text('open'));
}
