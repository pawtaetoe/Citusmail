// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Saving an account's settings and secret, and what a refusing keychain undoes.

import 'package:citusmail/src/services/secret_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_oauth/mail_oauth.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_setup/mail_setup.dart';
import 'package:mail_store/mail_store.dart';

import 'support/test_app.dart';

final _found = DiscoveredSettings(
  email: 'new@example.com',
  imap: ServerCandidate('imap.example.com', 143, ConnectionSecurity.startTls),
  smtp: ServerCandidate(
    'smtp.example.com',
    465,
    ConnectionSecurity.implicitTls,
  ),
  username: 'newuser',
  source: DiscoverySource.manual,
);

final _tokens = OAuthTokens(
  accessToken: 'AT',
  refreshToken: 'RT',
  expiresAt: DateTime.utc(2030),
);

void main() {
  late TestApp app;
  setUp(() async => app = await TestApp.create());
  tearDown(() => app.dispose());

  MemorySecrets secrets() => app.services.secrets as MemorySecrets;

  void refuseWrites() =>
      secrets().onWrite = (_) =>
          throw const SecretStoreUnavailableException('refused');

  final refused = throwsA(isA<SecretStoreUnavailableException>());

  Account? stored(String email) =>
      app.store.accounts.all().where((a) => a.email == email).firstOrNull;

  Account oauthAccount({bool synced = false}) {
    final account = NewAccount(
      email: 'new@example.com',
      username: 'newuser',
      oauthProvider: 'google',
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
    );
    return synced
        ? app.store.accounts.addFromSync(
            account,
            createdAt: DateTime.utc(2026, 11, 2),
          )
        : app.store.accounts.add(account);
  }

  void expectFoundServers(Account account) {
    expect(account.username, 'newuser');
    expect(account.imap.host, 'imap.example.com');
    expect(account.imap.port, 143);
    expect(account.imap.security, ConnectionSecurity.startTls);
    expect(account.smtp.host, 'smtp.example.com');
    expect(account.smtp.port, 465);
    expect(account.smtp.security, ConnectionSecurity.implicitTls);
  }

  test('a password account is stored before its password', () async {
    Account? atWrite;
    secrets().onWrite = (_) => atWrite = stored('new@example.com');
    final added = await app.services.addAccount(
      _found,
      'pw',
      displayName: 'New',
    );
    expect(atWrite?.id, added.id);
    expect(added.displayName, 'New');
    expect(added.oauthProvider, isNull);
    expectFoundServers(added);
    expect(await secrets().read(added.keychainKey), 'pw');
  });

  test('an OAuth account keeps its provider and tokens', () async {
    final added = await app.services.addOAuthAccount(
      _found,
      OAuthProvider.microsoft,
      _tokens,
      displayName: 'New',
    );
    expect(added.displayName, 'New');
    expect(added.oauthProvider, 'microsoft');
    expectFoundServers(added);
    expect(await secrets().read(added.keychainKey), _tokens.toJson());
  });

  test('a refused password leaves no account', () async {
    refuseWrites();
    await expectLater(app.services.addAccount(_found, 'pw'), refused);
    expect(stored('new@example.com'), isNull);
  });

  test('refused tokens leave no account', () async {
    refuseWrites();
    await expectLater(
      app.services.addOAuthAccount(_found, OAuthProvider.microsoft, _tokens),
      refused,
    );
    expect(stored('new@example.com'), isNull);
  });

  test('a waiting account is unchanged when the keychain refuses', () async {
    final waiting = oauthAccount(synced: true);
    refuseWrites();
    await expectLater(app.services.addAccount(_found, 'pw'), refused);
    final now = app.store.accounts.byId(waiting.id)!;
    expect(now.needsSignIn, isTrue);
    expect(now.oauthProvider, 'google');
    expect(now.imap.host, 'imap.gmail.com');
  });

  test('a replaced secret is saved before the account signs in', () async {
    final waiting = oauthAccount(synced: true);
    refuseWrites();
    await expectLater(app.services.replaceSecret(waiting, 'tokens'), refused);
    expect(app.store.accounts.byId(waiting.id)!.needsSignIn, isTrue);
  });

  test('an app password is saved after the store says password', () async {
    final google = oauthAccount();
    String? providerAtWrite = 'not written';
    secrets().onWrite = (_) =>
        providerAtWrite = app.store.accounts.byId(google.id)!.oauthProvider;
    await app.services.useAppPassword(google, 'abcdefghijklmnop');
    expect(providerAtWrite, isNull);
    expect(app.store.accounts.byId(google.id)!.usesOAuth, isFalse);
  });

  test('a refused app password keeps the OAuth sign-in', () async {
    final google = oauthAccount(synced: true);
    refuseWrites();
    await expectLater(
      app.services.useAppPassword(google, 'abcdefghijklmnop'),
      refused,
    );
    final now = app.store.accounts.byId(google.id)!;
    expect(now.oauthProvider, 'google');
    expect(now.needsSignIn, isTrue);
  });
}
