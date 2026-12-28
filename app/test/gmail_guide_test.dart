// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:io';

import 'package:citusmail/src/core/theme/citusmail_theme.dart';
import 'package:citusmail/src/features/accounts/state/gmail_guide.dart';
import 'package:citusmail/src/features/accounts/state/setup_controller.dart';
import 'package:citusmail/src/features/accounts/ui/setup_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_oauth/mail_oauth.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_setup/mail_setup.dart';
import 'package:mail_store/mail_store.dart';

final _account = Account(
  id: const AccountId(1),
  email: 'me@gmail.com',
  username: 'me@gmail.com',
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
  sortOrder: 0,
  createdAt: DateTime.utc(2026),
);

VerificationResult _refused(VerificationProblem problem, [String? text]) =>
    VerificationResult.failure(ServerRole.imap, problem, text ?? 'refused');

/// A setup with scripted discovery, checks and clipboard.
final class _Flow {
  _Flow({this.googleSignIn = false});

  final bool googleSignIn;
  DiscoveryResult discovery = const DiscoveryResult(null);
  final discovered = <String>[];
  final verifications = <VerificationResult>[];
  final verified = <(DiscoveredSettings, String)>[];
  final saved = <(DiscoveredSettings, String, String?)>[];
  final signedIn = <OAuthProvider>[];

  /// Thrown by the save, when set.
  Exception? saveError;

  /// When set, the next check, or the save, waits for it.
  Completer<VerificationResult>? pendingVerify;
  Completer<void>? pendingSave;
  String? clipboard;
  var clipboardReads = 0;
  var clipboardCleared = 0;

  late final controller = SetupController(
    discover: (email, {askMozillaConsent, onStep}) async {
      discovered.add(email);
      return discovery;
    },
    verify: (settings, password) async {
      verified.add((settings, password));
      if (pendingVerify case final pending?) return pending.future;
      return verifications.isEmpty
          ? const VerificationResult.success()
          : verifications.removeAt(0);
    },
    save: (settings, password, {displayName}) async {
      if (saveError case final error?) throw error;
      await pendingSave?.future;
      saved.add((settings, password, displayName));
      return _account;
    },
    oauthSignIn: (provider, email) async {
      signedIn.add(provider);
      throw const OAuthException(OAuthProblem.cancelled, 'test');
    },
    verifyOAuth: (settings, token) async => const VerificationResult.success(),
    saveOAuth: (settings, provider, tokens, {displayName}) async => _account,
    optionalProviderFor: (email) => email.endsWith('@gmail.com')
        ? OAuthProvider.google.withClientId('1-x.apps.googleusercontent.com')
        : null,
    googleSignIn: googleSignIn,
    readClipboard: () async {
      clipboardReads++;
      return clipboard;
    },
    clearClipboard: () async {
      clipboardCleared++;
      clipboard = '';
    },
  );

  GmailGuide get guide => (controller.state as SettingUpGmail).guide;
}

Future<bool> _noMozilla(String _) async => false;

/// Links the guide opens, instead of a browser.
List<String> _mockBrowser() {
  final opened = <String>[];
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/url_launcher'),
        (call) async {
          if (call.method == 'launch') {
            opened.add((call.arguments as Map)['url'] as String);
          }
          return true;
        },
      );
  return opened;
}

void main() {
  group('which addresses get the guide', () {
    test(
      'gmail.com and googlemail.com: straight to the guide, no lookup',
      () async {
        for (final email in ['me@gmail.com', 'Me@GoogleMail.com']) {
          final f = _Flow();
          await f.controller.start(
            email: email,
            password: '',
            askMozillaConsent: _noMozilla,
          );
          expect(f.controller.state, isA<SettingUpGmail>(), reason: email);
          expect(f.discovered, isEmpty);
          expect(f.guide.step, GmailStep.intro);
          expect(f.guide.workspace, isFalse);
          expect(f.guide.settings.imap, KnownProvider.gmail.imap);
          expect(f.guide.settings.smtp, KnownProvider.gmail.smtp);
        }
      },
    );

    test(
      'Google Workspace (by its MX records): the guide, password dropped',
      () async {
        final f = _Flow()
          ..discovery = DiscoveryResult(
            KnownProvider.gmail.settingsFor(
              'ana@company.example',
              source: DiscoverySource.mailHost,
            ),
            host: MailHost.google,
          );
        await f.controller.start(
          email: 'ana@company.example',
          password: 'Hunter2 and more',
          askMozillaConsent: _noMozilla,
        );
        expect(f.guide.workspace, isTrue);
        expect(f.guide.email, 'ana@company.example');
        expect(f.guide.settings.username, 'ana@company.example');
        expect(
          f.guide.code,
          isEmpty,
          reason: 'the Google password isn\'t kept',
        );
        expect(f.verified, isEmpty, reason: 'nothing sent anywhere');
      },
    );

    test('a settings file naming Gmail\'s servers is Workspace too', () async {
      final f = _Flow()
        ..discovery = DiscoveryResult(
          KnownProvider.gmail.settingsFor(
            'ana@company.example',
            source: DiscoverySource.httpsAutoconfig,
          ),
        );
      await f.controller.start(
        email: 'ana@company.example',
        password: 'x',
        askMozillaConsent: _noMozilla,
      );
      expect(f.controller.state, isA<SettingUpGmail>());
    });

    test(
      'Workspace with an app password typed: checked straight away',
      () async {
        final f = _Flow()
          ..discovery = DiscoveryResult(
            KnownProvider.gmail.settingsFor('ana@company.example'),
            host: MailHost.google,
          );
        await f.controller.start(
          email: 'ana@company.example',
          password: 'ABCD efgh IJKL mnop',
          askMozillaConsent: _noMozilla,
        );
        expect(f.verified.single.$2, 'abcdefghijklmnop');
        expect(f.controller.state, isA<SetupDone>());
      },
    );

    test('other domains keep the password and settings flow', () async {
      final f = _Flow()
        ..discovery = DiscoveryResult(
          DiscoveredSettings(
            email: 'me@foglane.cc',
            imap: const ServerCandidate(
              'foglane.cc',
              993,
              ConnectionSecurity.implicitTls,
            ),
            smtp: const ServerCandidate(
              'foglane.cc',
              465,
              ConnectionSecurity.implicitTls,
            ),
            username: 'me@foglane.cc',
            source: DiscoverySource.httpsAutoconfig,
          ),
        );
      await f.controller.start(
        email: 'me@foglane.cc',
        password: 'pw',
        askMozillaConsent: _noMozilla,
      );
      expect(f.controller.state, isA<ReviewingSettings>());
    });
  });

  group('Google sign-in switch', () {
    test(
      'off (public builds): no Google sign-in; Gmail goes to the guide',
      () async {
        final f = _Flow();
        expect(f.controller.canOffer(OAuthProvider.google), isFalse);
        expect(
          f.controller.canSignInWith(
            OAuthProvider.google.withClientId('1.apps.googleusercontent.com'),
          ),
          isFalse,
        );
        await f.controller.signInWithAny(
          OAuthProvider.google,
          email: 'me@gmail.com',
        );
        expect(f.controller.state, isA<SettingUpGmail>());
        expect(f.signedIn, isEmpty, reason: 'no browser sign-in');
        // Microsoft is not affected.
        expect(
          f.controller.canSignInWith(
            OAuthProvider.microsoft.withClientId('00000000-0000'),
          ),
          isTrue,
        );
      },
    );

    test('on (tester builds): Google can be offered', () {
      expect(
        _Flow(googleSignIn: true).controller.canOffer(
          OAuthProvider.google.withClientId('1-x.apps.googleusercontent.com'),
        ),
        isTrue,
      );
    });

    Future<void> showForm(WidgetTester tester, _Flow f) async {
      await tester.pumpWidget(
        MaterialApp(
          home: SetupPage(controller: f.controller, onDone: (_) {}),
        ),
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Email address'),
        'me@gmail.com',
      );
      await tester.pump();
    }

    testWidgets('off: no Google button anywhere on the form', (tester) async {
      await showForm(tester, _Flow());
      expect(find.textContaining('Google'), findsNothing);
      expect(find.byKey(const Key('optional-sign-in')), findsNothing);
      expect(find.byKey(const Key('own-client')), findsNothing);
    });

    testWidgets('on: Google is a second, labelled way under the guide', (
      tester,
    ) async {
      await showForm(tester, _Flow(googleSignIn: true));
      expect(find.text('Continue'), findsOneWidget);
      expect(find.text('Sign in with Google (testers)'), findsOneWidget);
    });
  });

  group('the guide', () {
    Future<_Flow> open(
      WidgetTester tester, {
      Size size = const Size(390, 844),
    }) async {
      tester.view.physicalSize = size * 2;
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final f = _Flow();
      await tester.pumpWidget(
        MaterialApp(
          theme: CitusmailTheme.light(),
          home: SetupPage(controller: f.controller, onDone: (_) {}),
        ),
      );
      await f.controller.startGmail(email: 'me@gmail.com');
      await tester.pumpAndSettle();
      return f;
    }

    Future<void> tap(WidgetTester tester, Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    testWidgets('intro, steps 1 to 4, then the account is added', (
      tester,
    ) async {
      final opened = _mockBrowser();
      final semantics = tester.ensureSemantics();
      final f = await open(tester);
      expect(find.text('Connect your Gmail'), findsOneWidget);
      expect(find.text(GmailGuideText.intro), findsOneWidget);
      expect(find.textContaining('imap.gmail.com'), findsNothing);

      await tap(tester, find.text('Why?'));
      expect(find.text(GmailGuideText.why), findsOneWidget);

      await tap(tester, find.text('Start'));
      expect(find.text('Step 1 of 4'), findsOneWidget);
      expect(
        find.bySemanticsLabel('Step 1 of 4. Turn on 2-Step Verification'),
        findsOneWidget,
      );
      await tap(tester, find.text('Open Google settings'));
      expect(opened, [GmailGuideText.twoStepUrl]);
      expect(find.text('Already on? Just continue.'), findsOneWidget);
      await tap(tester, find.text('It\'s on — continue'));

      expect(
        find.bySemanticsLabel('Step 2 of 4. Create an app password'),
        findsOneWidget,
      );
      await tap(tester, find.text('Create app password'));
      expect(opened.last, GmailGuideText.appPasswordsUrl);
      await tap(tester, find.text('Don\'t see app passwords?'));
      expect(find.textContaining('Ask them.'), findsOneWidget);
      await tap(tester, find.text('I copied the code — continue'));

      expect(find.text('Step 3 of 4'), findsOneWidget);
      final field = find.byKey(const Key('gmail-code'));
      expect(tester.widget<TextField>(field).obscureText, isTrue);
      await tester.enterText(field, 'ABCD efgh ijkl mn');
      await tester.pump();
      expect(find.text(GmailGuideText.codeHint), findsOneWidget);
      await tester.enterText(field, 'ABCD efgh ijkl mnop');
      await tester.pump();
      expect(find.text(GmailGuideText.codeHint), findsNothing);
      await tap(tester, find.byTooltip('Show code'));
      expect(tester.widget<TextField>(field).obscureText, isFalse);

      // Advanced shows the servers; nothing before.
      await tap(tester, find.text('Advanced'));
      expect(find.textContaining('imap.gmail.com, port 993'), findsOneWidget);
      expect(find.textContaining('smtp.gmail.com, port 465'), findsOneWidget);

      await tester.ensureVisible(find.text('Connect'));
      await tester.tap(find.text('Connect'));
      await tester.pump();
      await tester.pump();
      expect(f.verified.single.$2, 'abcdefghijklmnop');
      expect(f.saved.single.$2, 'abcdefghijklmnop');
      expect(f.controller.state, isA<SetupDone>());
      semantics.dispose();
    });

    testWidgets('a spinner says what is happening while Gmail checks', (
      tester,
    ) async {
      final f = await open(tester);
      final check = Completer<VerificationResult>();
      final guide = GmailGuide(
        email: 'me@gmail.com',
        settings: KnownProvider.gmail.settingsFor('me@gmail.com'),
        check: (_) => check.future,
        save: (_) async {},
        code: 'abcdefghijklmnop',
        step: GmailStep.paste,
      );
      addTearDown(guide.dispose);
      expect(f.controller.state, isA<SettingUpGmail>());
      final pending = guide.connect();
      expect(guide.step, GmailStep.connect);
      expect(guide.connecting, isTrue);
      check.complete(const VerificationResult.success());
      await pending;
      expect(guide.connected, isTrue);
    });

    for (final (how, stop) in <(String, Future<void> Function(WidgetTester))>[
      ('Cancel', (tester) => tester.tap(find.text('Cancel'))),
      ('the system Back', (tester) => tester.binding.handlePopRoute()),
    ]) {
      testWidgets('$how stops the check: the code stays, a late answer saves '
          'nothing, and Connect works again', (tester) async {
        final f = await open(tester);
        final first = f.pendingVerify = Completer<VerificationResult>();
        f.guide
          ..setCode('abcdefghijklmnop')
          ..haveCode();
        unawaited(f.guide.connect());
        await tester.pump();
        expect(find.text(GmailGuideText.checking), findsOneWidget);
        await stop(tester);
        await tester.pumpAndSettle();
        expect(find.text(GmailGuideText.pasteTitle), findsOneWidget);
        expect(f.guide.code, 'abcdefghijklmnop');

        // The second check runs while the first one's answer comes in.
        final second = f.pendingVerify = Completer<VerificationResult>();
        unawaited(f.guide.connect());
        first.complete(const VerificationResult.success());
        await tester.pump();
        expect(f.saved, isEmpty);
        expect(find.text(GmailGuideText.checking), findsOneWidget);

        second.complete(const VerificationResult.success());
        await tester.pump();
        expect(f.saved, hasLength(1));
        expect(f.controller.state, isA<SetupDone>());
      });
    }

    testWidgets('while the account is saved there is no Cancel and no Back', (
      tester,
    ) async {
      final f = await open(tester);
      final save = f.pendingSave = Completer<void>();
      f.guide
        ..setCode('abcdefghijklmnop')
        ..haveCode();
      unawaited(f.guide.connect());
      await tester.pump();
      await tester.pump();
      expect(find.text(GmailGuideText.saving), findsOneWidget);
      expect(find.text('Cancel'), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(f.guide.saving, isTrue);
      expect(find.text(GmailGuideText.saving), findsOneWidget);
      save.complete();
      await tester.pump();
      expect(f.saved, hasLength(1));
      expect(f.controller.state, isA<SetupDone>());
    });

    test('a guide left during the check saves nothing', () async {
      final check = Completer<VerificationResult>();
      var saves = 0;
      final guide = GmailGuide(
        email: 'me@gmail.com',
        settings: KnownProvider.gmail.settingsFor('me@gmail.com'),
        check: (_) => check.future,
        save: (_) async => saves++,
        code: 'abcdefghijklmnop',
        step: GmailStep.paste,
      );
      final pending = guide.connect();
      guide.dispose();
      check.complete(const VerificationResult.success());
      await pending;
      expect(saves, 0);
    });

    testWidgets('an address already added: back to the form, saying so', (
      tester,
    ) async {
      final f = _Flow()..saveError = DuplicateAccountException('me@gmail.com');
      await tester.pumpWidget(
        MaterialApp(
          home: SetupPage(controller: f.controller, onDone: (_) {}),
        ),
      );
      await f.controller.startGmail(
        email: 'me@gmail.com',
        code: 'abcdefghijklmnop',
      );
      await tester.pumpAndSettle();
      expect(
        (f.controller.state as EnteringCredentials).error,
        'This account is already added.',
      );
      expect(find.text('This account is already added.'), findsOneWidget);
      expect(find.text(GmailGuideText.checking), findsNothing);
      expect(f.saved, isEmpty);
    });

    test('a check that throws stops "Checking" and says so', () async {
      final guide = GmailGuide(
        email: 'me@gmail.com',
        settings: KnownProvider.gmail.settingsFor('me@gmail.com'),
        check: (_) async => throw const FileSystemException('locked'),
        save: (_) async {},
        code: 'abcdefghijklmnop',
        step: GmailStep.paste,
      );
      addTearDown(guide.dispose);
      var notified = 0;
      guide.addListener(() => notified++);
      await guide.connect();
      expect(guide.connecting, isFalse);
      expect(guide.connected, isFalse);
      expect(guide.step, GmailStep.connect);
      expect(
        guide.error,
        'Couldn\'t connect. It may have moved, or access was denied.',
      );
      expect(notified, 2, reason: 'started, then failed');
      expect(guide.canConnect, isTrue, reason: 'Try again works');
      guide.otherCode();
      expect(guide.error, isNull);
    });

    testWidgets('the system Back steps back inside the guide', (tester) async {
      final f = await open(tester);
      f.guide
        ..begin()
        ..next();
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(f.guide.step, GmailStep.twoStep);
      await tester.binding.handlePopRoute();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(f.controller.state, isA<EnteringCredentials>());
    });

    testWidgets('fits a phone at twice the text size, and a desktop', (
      tester,
    ) async {
      for (final size in [const Size(360, 640), const Size(1280, 800)]) {
        final f = await open(tester, size: size);
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        for (final step in [
          GmailStep.intro,
          GmailStep.twoStep,
          GmailStep.create,
          GmailStep.paste,
        ]) {
          f.guide.goToForTest(step);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: '$size $step');
        }
        f.guide.setCode('abcd');
        f.verifications.add(_refused(VerificationProblem.imapDisabled));
        await f.guide.connect();
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '$size failure');
      }
    });
  });

  group('what Gmail says, in plain words', () {
    Future<_Flow> failWith(
      WidgetTester tester,
      VerificationResult refusal,
    ) async {
      tester.view.physicalSize = const Size(780, 1688);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final f = _Flow()..verifications.add(refusal);
      await tester.pumpWidget(
        MaterialApp(
          home: SetupPage(controller: f.controller, onDone: (_) {}),
        ),
      );
      await f.controller.startGmail(
        email: 'me@gmail.com',
        code: 'abcdefghijklmnop',
      );
      await tester.pumpAndSettle();
      expect(f.guide.step, GmailStep.connect);
      expect(find.text('Couldn\'t connect'), findsOneWidget);
      return f;
    }

    testWidgets('the normal Google password: back to Step 2', (tester) async {
      final f = await failWith(
        tester,
        _refused(VerificationProblem.appPasswordRequired),
      );
      expect(
        find.text(
          'That looks like your normal Google password. Gmail needs the '
          '16-letter app password from Step 2.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Back to Step 2'));
      await tester.pumpAndSettle();
      expect(f.guide.step, GmailStep.create);
      expect(f.guide.code, isEmpty, reason: 'the refused one is dropped');
    });

    testWidgets('a wrong or revoked code: make a new one', (tester) async {
      final f = await failWith(
        tester,
        _refused(VerificationProblem.credentials),
      );
      expect(
        find.text(
          'Gmail didn\'t accept this code. Create a new app password and '
          'paste it here.',
        ),
        findsOneWidget,
      );
      expect(find.text('Create a new app password'), findsOneWidget);
      await tester.tap(find.text('Paste another code'));
      await tester.pumpAndSettle();
      expect(f.guide.step, GmailStep.paste);
    });

    testWidgets('IMAP off: where to turn it on', (tester) async {
      final opened = _mockBrowser();
      await failWith(tester, _refused(VerificationProblem.imapDisabled));
      expect(find.textContaining('Forwarding and POP/IMAP'), findsOneWidget);
      await tester.tap(find.text('Open Gmail settings'));
      await tester.pumpAndSettle();
      expect(opened, [GmailGuideText.gmailImapSettingsUrl]);
    });

    testWidgets('IMAP off by the administrator: ask them', (tester) async {
      final f = await failWith(
        tester,
        _refused(VerificationProblem.imapDisabledByAdmin),
      );
      expect(find.textContaining('Ask your administrator'), findsOneWidget);
      await tester.tap(find.text('Try again'));
      await tester.pump();
      await tester.pump();
      expect(f.verified, hasLength(2));
      expect(f.controller.state, isA<SetupDone>());
    });

    testWidgets('a sign-in on the web first', (tester) async {
      await failWith(tester, _refused(VerificationProblem.webLoginRequired));
      expect(
        find.textContaining('sign in on its website once'),
        findsOneWidget,
      );
      expect(find.text('Open Gmail'), findsOneWidget);
    });

    testWidgets('busy: wait and try again', (tester) async {
      await failWith(tester, _refused(VerificationProblem.busy));
      expect(find.textContaining('Wait a few minutes'), findsOneWidget);
    });

    testWidgets('offline: the usual message', (tester) async {
      await failWith(
        tester,
        _refused(VerificationProblem.network, 'connection refused'),
      );
      expect(
        find.textContaining('Couldn\'t reach imap.gmail.com:993'),
        findsOneWidget,
      );
      expect(find.text('Try again'), findsOneWidget);
    });

    test('every refusal has its own wording', () {
      final settings = KnownProvider.gmail.settingsFor('me@gmail.com');
      final texts = {
        for (final p in GmailProblem.values)
          GmailGuideText.problem(
            p,
            _refused(VerificationProblem.server),
            settings,
          ),
      };
      expect(texts, hasLength(GmailProblem.values.length));
      expect(
        GmailProblem.of(_refused(VerificationProblem.certificate)),
        GmailProblem.other,
      );
    });
  });

  group('coming back from the browser', () {
    Future<_Flow> onCreateStep(WidgetTester tester) async {
      _mockBrowser();
      final f = _Flow();
      await tester.pumpWidget(
        MaterialApp(
          home: SetupPage(controller: f.controller, onDone: (_) {}),
        ),
      );
      await f.controller.startGmail(email: 'me@gmail.com');
      f.guide
        ..begin()
        ..next();
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Create app password'));
      await tester.tap(find.text('Create app password'));
      await tester.pumpAndSettle();
      return f;
    }

    void background(WidgetTester tester) {
      tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.hidden)
        ..handleAppLifecycleStateChanged(AppLifecycleState.paused);
    }

    void foreground(WidgetTester tester) {
      tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.hidden)
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    }

    testWidgets('the guide is where it was, and offers the copied code', (
      tester,
    ) async {
      final f = await onCreateStep(tester);
      expect(f.clipboardReads, 0, reason: 'never read without a reason');
      background(tester);
      f.clipboard = 'abcd efgh ijkl mnop';
      await tester.pump();
      expect(f.clipboardReads, 0, reason: 'not while in the background');
      foreground(tester);
      await tester.pumpAndSettle();
      expect(f.guide.step, GmailStep.create);
      expect(find.text('Use the code you copied?'), findsOneWidget);

      await tester.tap(find.text('Use it'));
      await tester.pumpAndSettle();
      expect(f.guide.step, GmailStep.paste);
      expect(f.guide.normalizedCode, 'abcdefghijklmnop');
      expect(f.guide.hasSuggestion, isFalse);
      expect(find.text('Use the code you copied?'), findsNothing);

      await tester.ensureVisible(find.text('Connect'));
      await tester.tap(find.text('Connect'));
      for (var i = 0; i < 5; i++) {
        await tester.pump();
      }
      expect(f.saved.single.$2, 'abcdefghijklmnop');
      // Saved: the code is taken off the clipboard.
      expect(f.clipboardCleared, 1);
      expect(f.clipboard, isEmpty);
    });

    testWidgets('anything but a code on the clipboard is not offered', (
      tester,
    ) async {
      final f = await onCreateStep(tester);
      f.clipboard = 'https://example.com/some link';
      background(tester);
      foreground(tester);
      await tester.pumpAndSettle();
      expect(f.clipboardReads, 1);
      expect(find.text('Use the code you copied?'), findsNothing);
    });

    testWidgets('No thanks forgets the suggestion', (tester) async {
      final f = await onCreateStep(tester);
      f.clipboard = 'abcdefghijklmnop';
      background(tester);
      foreground(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.text('No thanks'));
      await tester.pumpAndSettle();
      expect(f.guide.hasSuggestion, isFalse);
      expect(f.guide.code, isEmpty);
    });

    testWidgets('without a visit to Google\'s page, nothing is read', (
      tester,
    ) async {
      final f = _Flow()..clipboard = 'abcdefghijklmnop';
      await tester.pumpWidget(
        MaterialApp(
          home: SetupPage(controller: f.controller, onDone: (_) {}),
        ),
      );
      await f.controller.startGmail(email: 'me@gmail.com');
      f.guide.haveCode();
      await tester.pumpAndSettle();
      background(tester);
      foreground(tester);
      await tester.pumpAndSettle();
      expect(f.clipboardReads, 0);
    });

    testWidgets('Paste reads the clipboard on the tap', (tester) async {
      final f = _Flow()..clipboard = ' ABCD EFGH IJKL MNOP ';
      await tester.pumpWidget(
        MaterialApp(
          home: SetupPage(controller: f.controller, onDone: (_) {}),
        ),
      );
      await f.controller.startGmail(email: 'me@gmail.com');
      f.guide.haveCode();
      await tester.pumpAndSettle();
      expect(f.clipboardReads, 0);
      await tester.tap(find.text('Paste'));
      await tester.pumpAndSettle();
      expect(f.clipboardReads, 1);
      expect(f.guide.normalizedCode, 'abcdefghijklmnop');
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('gmail-code')))
            .controller!
            .text,
        'ABCD EFGH IJKL MNOP',
      );
    });

    testWidgets('a rebuilt screen keeps the step and the code', (tester) async {
      final f = _Flow();
      Widget page() => MaterialApp(
        home: SetupPage(controller: f.controller, onDone: (_) {}),
      );
      await tester.pumpWidget(page());
      await f.controller.startGmail(email: 'me@gmail.com');
      f.guide.haveCode();
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('gmail-code')), 'abcd efgh');
      // The app lock (or anything) replaces the screen, then it is back.
      await tester.pumpWidget(const MaterialApp(home: Text('locked')));
      await tester.pumpWidget(page());
      await tester.pumpAndSettle();
      expect(f.guide.step, GmailStep.paste);
      expect(find.text('Step 3 of 4'), findsOneWidget);
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('gmail-code')))
            .controller!
            .text,
        'abcd efgh',
      );
    });
  });
}
