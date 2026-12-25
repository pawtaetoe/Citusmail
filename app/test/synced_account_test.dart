// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// An account that came from another device: it waits for sign-in here.

import 'package:citusmail/src/core/theme/citusmail_theme.dart';
import 'package:citusmail/src/features/accounts/state/reconnect.dart';
import 'package:citusmail/src/features/accounts/ui/reconnect_dialog.dart';
import 'package:citusmail/src/features/inbox/state/mail_controller.dart';
import 'package:citusmail/src/features/inbox/ui/sidebar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_oauth/mail_oauth.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_setup/mail_setup.dart';
import 'package:mail_store/mail_store.dart';

import 'support/test_app.dart';

ServerSettings _server(String host, int port) => ServerSettings(
  host: host,
  port: port,
  security: ConnectionSecurity.implicitTls,
);

void main() {
  late TestApp app;
  setUp(() async => app = await TestApp.create());
  tearDown(() => app.dispose());

  Account synced({String? oauthProvider}) => app.store.accounts.addFromSync(
    NewAccount(
      email: 'bob@example.com',
      username: 'bob@example.com',
      oauthProvider: oauthProvider,
      imap: _server('imap.example.com', 993),
      smtp: _server('smtp.example.com', 465),
    ),
    createdAt: DateTime.utc(2026, 11, 2, 8),
  );

  Future<void> showSidebar(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = MailController(app.services);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: CitusmailTheme.light(),
        home: Scaffold(
          body: SizedBox(
            width: 280,
            child: Sidebar(
              controller: controller,
              onAddAccount: () {},
              onRemoveAccount: (_) {},
              onReconnectAccount: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  group('in the sidebar', () {
    testWidgets('asks for its password before any sync', (tester) async {
      synced();
      await showSidebar(tester);
      expect(find.text('Password needed'), findsOneWidget);
    });

    testWidgets('one with a provider asks to sign in', (tester) async {
      synced(oauthProvider: 'microsoft');
      await showSidebar(tester);
      expect(find.text('Sign in needed'), findsOneWidget);
      expect(find.text('Password needed'), findsNothing);
    });

    testWidgets('a signed-in one asks nothing', (tester) async {
      app.store.accounts.markSignedIn(synced().id);
      await showSidebar(tester);
      expect(find.text('Password needed'), findsNothing);
    });
  });

  testWidgets('the dialog says where it came from, and saves the password', (
    tester,
  ) async {
    final bob = synced();
    final saved = <String>[];
    final reconnector = Reconnector(
      verify: (settings, password) async => const VerificationResult.success(),
      verifyOAuth: (settings, token) async =>
          const VerificationResult.success(),
      oauthSignIn: (provider, email) async => throw StateError('no'),
      readSecret: (key) async => null,
      save: (account, secret) async => saved.add(secret),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: CitusmailTheme.light(),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => ReconnectDialog.show(context, bob, reconnector),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('Enter password'), findsOneWidget);
    expect(find.textContaining('Added on another device'), findsOneWidget);
    expect(
      tester
          .widget<Text>(find.byKey(const Key('reconnect-server')))
          .textSpan!
          .toPlainText(),
      'Incoming server: imap.example.com',
    );
    await tester.enterText(find.widgetWithText(TextField, 'Password'), 'pw');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(saved, ['pw']);
  });

  test('a provider sign-in never starts for servers not its own', () async {
    final bob = synced(oauthProvider: 'microsoft');
    var signIns = 0;
    final reconnector = Reconnector(
      verify: (settings, password) async => const VerificationResult.success(),
      verifyOAuth: (settings, token) async =>
          const VerificationResult.success(),
      oauthSignIn: (provider, email) async {
        signIns++;
        throw StateError('no');
      },
      readSecret: (key) async => null,
      save: (account, secret) async => fail('nothing is saved'),
      ownClient: (id) async => OAuthRegistration('own-client'),
    );
    final error = await reconnector.signInAgain(bob);
    expect(error, contains("imap.example.com isn't a Microsoft mail server"));
    expect(signIns, 0);
  });

  group('in the app services', () {
    test('a password signs it in', () async {
      final bob = synced();
      await app.services.replaceSecret(bob, 'pw');
      expect(app.store.accounts.byId(bob.id)!.needsSignIn, isFalse);
      expect(await app.services.secrets.read(bob.keychainKey), 'pw');
    });

    test('adding the same address signs it in, not a second one', () async {
      final bob = synced();
      final before = app.store.accounts.all().length;
      final added = await app.services.addAccount(
        DiscoveredSettings(
          email: 'Bob@example.com',
          imap: ServerCandidate(
            'mail.example.com',
            993,
            ConnectionSecurity.implicitTls,
          ),
          smtp: ServerCandidate(
            'mail.example.com',
            465,
            ConnectionSecurity.implicitTls,
          ),
          username: 'bob',
          source: DiscoverySource.httpAutoconfig,
        ),
        'pw',
      );
      expect(added.id, bob.id);
      expect(added.needsSignIn, isFalse);
      expect(added.imap.host, 'mail.example.com');
      expect(added.createdAt, bob.createdAt);
      expect(app.store.accounts.all(), hasLength(before));
      expect(await app.services.secrets.read(bob.keychainKey), 'pw');
    });

    test('removing one tells the other devices', () async {
      final bob = synced();
      await app.services.removeAccount(bob);
      expect(app.store.accounts.byId(bob.id), isNull);
      expect(
        app.store.appDataSync.tombstones().map((t) => t.key),
        contains(AppDataKeys.account('bob@example.com')),
      );
    });
  });
}
