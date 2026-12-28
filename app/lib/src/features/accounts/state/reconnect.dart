// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:mail_oauth/mail_oauth.dart';
import 'package:mail_setup/mail_setup.dart';
import 'package:mail_store/mail_store.dart';

import '../../../app/app.dart' show appName;
import 'cancellable_sign_in.dart';
import 'google_sign_in.dart';
import 'setup_controller.dart';

/// Gives a saved account a new password, or a new OAuth sign-in, without
/// removing it: the new secret is checked with a real login first, and
/// only then replaces the old one in the keychain. Mail, folders and
/// settings stay as they are.
final class Reconnector {
  Reconnector({
    required this._verify,
    required this._verifyOAuth,
    required OAuthSignInFn oauthSignIn,
    void Function()? cancelOAuthSignIn,
    required this._readSecret,
    required this._save,
    this._ownClient,
    this._useAppPassword,
    this.googleSignIn = googleSignInEnabled,
  }) : _browserSignIn = CancellableSignIn(oauthSignIn, cancelOAuthSignIn);

  /// Whether this build offers Google sign-in. Off, a Google account
  /// reconnects with an app password instead ([needsAppPasswordGuide]).
  final bool googleSignIn;

  final VerifyFn _verify;
  final VerifyOAuthFn _verifyOAuth;
  final CancellableSignIn _browserSignIn;
  final Future<String?> Function(String key) _readSecret;
  final Future<void> Function(Account account, String secret) _save;
  final OwnClientFn? _ownClient;

  /// Saves a checked app password for an account, moving it off OAuth if
  /// it used that ([AppServices.useAppPassword]).
  final Future<void> Function(Account account, String password)?
  _useAppPassword;

  /// Whether [account] reconnects through the guided Gmail setup: a
  /// Google sign-in this build doesn't offer.
  bool needsAppPasswordGuide(Account account) =>
      !googleSignIn && account.oauthProvider == OAuthProvider.google.id;

  /// Why an OAuth [account] can't reconnect: a server that isn't its
  /// provider's, which would get the token or app password. Else null.
  static String? serverProblem(Account account) {
    final provider = switch (account.oauthProvider) {
      final id? => OAuthProvider.byId(id),
      null => null,
    };
    final imap = account.imap.host, smtp = account.smtp.host;
    if (provider == null || provider.servesHosts(imap, smtp)) return null;
    final other = imap.toLowerCase() == provider.imapHost ? smtp : imap;
    return '$other isn\'t a ${provider.name} mail server. '
        'Remove this account and add it again.';
  }

  /// Whether [account] is on Gmail's servers (the guide can help).
  static bool isGmail(Account account) =>
      KnownProvider.forImapHost(account.imap.host) == KnownProvider.gmail;

  /// The guide's check for [account]: [code] with a password login on the
  /// account's own servers. Saves nothing.
  Future<VerificationResult> checkAppPassword(
    Account account,
    String code,
  ) async {
    if (serverProblem(account) case final problem?) {
      return VerificationResult.failure(
        ServerRole.imap,
        VerificationProblem.server,
        problem,
      );
    }
    return _verify(settingsOf(account), code);
  }

  /// Saves a [code] that passed [checkAppPassword], in place of the old
  /// password or sign-in.
  Future<void> saveAppPassword(Account account, String code) =>
      (_useAppPassword ?? _save)(account, code);

  /// The account's saved settings, for checking a login.
  static DiscoveredSettings settingsOf(Account a) => DiscoveredSettings(
    email: a.email,
    imap: ServerCandidate(a.imap.host, a.imap.port, a.imap.security),
    smtp: ServerCandidate(a.smtp.host, a.smtp.port, a.smtp.security),
    username: a.username,
    source: DiscoverySource.manual,
  );

  /// Checks [password] and saves it. Returns what went wrong, or null.
  Future<String?> usePassword(Account account, String password) async {
    final settings = settingsOf(account);
    final secret =
        KnownProvider.forImapHost(account.imap.host)
            ?.normalizePassword(password) ??
        password;
    if (secret.isEmpty) return 'Enter the password.';
    final result = await _verify(settings, secret);
    if (!result.succeeded) return SetupText.problem(result, settings);
    await _save(account, secret);
    return null;
  }

  /// The provider an OAuth account signs in with again: the client that
  /// signed it in before (its refresh token belongs to it), else this
  /// build's, else the user's own. Null when there is none.
  Future<OAuthProvider?> providerFor(Account account) async {
    final provider = switch (account.oauthProvider) {
      final id? => OAuthProvider.byId(id),
      null => null,
    };
    if (provider == null) return null;
    final previous = OAuthTokens.fromJson(
      await _readSecret(account.keychainKey),
    );
    if (previous?.registration case final own?) {
      return provider.withRegistration(own);
    }
    if (provider.configured) return provider;
    final own = await _ownClient?.call(provider.id);
    return own == null ? null : provider.withRegistration(own);
  }

  /// Runs the browser sign-in for [account] again, checks the mail
  /// servers with it, and saves the new tokens. Returns what went wrong,
  /// or null. Throws [SignInCancelled] once [cancelSignIn] stopped it:
  /// nothing is saved, whatever the browser answers later.
  Future<String?> signInAgain(Account account) async {
    if (needsAppPasswordGuide(account)) {
      return 'Google sign-in isn\'t available in this version. Reconnect '
          'with an app password.';
    }
    final provider = await providerFor(account);
    if (provider == null) {
      return 'This copy of $appName can\'t sign in to '
          '${account.oauthProvider ?? 'this provider'} accounts.';
    }
    if (serverProblem(account) case final problem?) return problem;
    final OAuthTokens tokens;
    try {
      tokens = (await _browserSignIn.run(
        provider,
        account.email,
      )).issuedTo(provider.ownRegistration);
    } on OAuthException catch (e) {
      return switch (e.problem) {
        OAuthProblem.cancelled => 'Sign-in was cancelled.',
        OAuthProblem.network =>
          'Couldn\'t reach ${provider.name}. Check your connection.',
        _ => '${provider.name} didn\'t complete the sign-in: ${e.message}',
      };
    } on TimeoutException {
      return 'Sign-in took too long. Try again.';
    }
    final settings = settingsOf(account);
    final result = await _verifyOAuth(settings, tokens.accessToken);
    if (!result.succeeded) {
      // Most often: signed in as someone else in the browser.
      return '${SetupText.problem(result, settings)} Make sure you signed in as '
          '${account.email}.';
    }
    await _save(account, tokens.toJson());
    return null;
  }

  /// Stops waiting for the browser sign-in [signInAgain] opened.
  void cancelSignIn() => _browserSignIn.cancel();
}
