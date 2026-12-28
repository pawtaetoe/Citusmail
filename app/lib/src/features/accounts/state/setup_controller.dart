// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:mail_oauth/mail_oauth.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_setup/mail_setup.dart';
import 'package:mail_store/mail_store.dart';

import '../../../app/app.dart' show appName;
import '../../../core/text/problem_text.dart';
import 'cancellable_sign_in.dart';
import 'gmail_guide.dart';
import 'google_sign_in.dart';
import 'setup_state.dart';
import 'setup_text.dart';

export 'setup_state.dart';
export 'setup_text.dart';

typedef DiscoverFn = Future<DiscoveryResult> Function(
  String email, {
  Future<bool> Function(String domain)? askMozillaConsent,
  void Function(DiscoveryStep step)? onStep,
});
typedef VerifyFn = Future<VerificationResult> Function(
  DiscoveredSettings settings,
  String password,
);
typedef SaveFn = Future<Account> Function(
  DiscoveredSettings settings,
  String password, {
  String? displayName,
});

/// After a host name mismatch: the shared hosting server's own name, if
/// the certificate covers it and it passes the certificate check
/// ([HostingServerFinder.find]).
typedef FindHostingServerFn = Future<String?> Function(
  DiscoveredSettings settings,
  VerificationResult failure,
);

/// Checks settings with an access token (XOAUTH2).
typedef VerifyOAuthFn = Future<VerificationResult> Function(
  DiscoveredSettings settings,
  String accessToken,
);

/// The user's own registration with a provider, if saved.
typedef OwnClientFn = Future<OAuthRegistration?> Function(String providerId);

/// Saves the user's own registration with a provider.
typedef SaveOwnClientFn = Future<void> Function(
  String providerId,
  OAuthRegistration registration,
);

typedef SaveOAuthFn = Future<Account> Function(
  DiscoveredSettings settings,
  OAuthProvider provider,
  OAuthTokens tokens, {
  String? displayName,
});

/// Drives account setup: discover, confirm, verify with a real login, save.
///
/// The password stays in memory only until the account is saved (then it
/// lives in the keychain) or the flow is abandoned.
final class SetupController extends ChangeNotifier {
  SetupController({
    required this._discover,
    required this._verify,
    required this._save,
    this._oauthSignIn,
    this._cancelOAuthSignIn,
    this._verifyOAuth,
    this._saveOAuth,
    this._ownClient,
    this._saveOwnClient,
    this._findHostingServer,
    this.providerFor = defaultProviderFor,
    this.hostedProvider = defaultHostedProvider,
    this.optionalProviderFor = defaultOptionalProviderFor,
    this.googleSignIn = googleSignInEnabled,
    this._readClipboard,
    this._clearClipboard,
  });

  /// Whether this build offers Google sign-in ([googleSignInEnabled]).
  /// Off, Gmail and Google Workspace always use the app password guide.
  final bool googleSignIn;

  final ReadClipboard? _readClipboard;
  final Future<void> Function()? _clearClipboard;

  final DiscoverFn _discover;
  final VerifyFn _verify;
  final SaveFn _save;
  final OAuthSignInFn? _oauthSignIn;

  /// Stops a running [_oauthSignIn] (closes its browser wait).
  final void Function()? _cancelOAuthSignIn;
  late final _browserSignIn = CancellableSignIn(
    _oauthSignIn!,
    _cancelOAuthSignIn,
  );
  final VerifyOAuthFn? _verifyOAuth;
  final SaveOAuthFn? _saveOAuth;
  final OwnClientFn? _ownClient;
  final SaveOwnClientFn? _saveOwnClient;
  final FindHostingServerFn? _findHostingServer;

  /// A provider an address may sign in with instead of a password (Gmail:
  /// Google), whether or not this build has a registration for it.
  final OAuthProvider? Function(String email) optionalProviderFor;

  static OAuthProvider? defaultOptionalProviderFor(String email) {
    final at = email.trim().lastIndexOf('@');
    return at < 0
        ? null
        : OAuthProvider.optionalForDomain(email.trim().substring(at + 1));
  }

  /// Whether to offer signing in with [provider] (built in, or the user's
  /// own registration can be entered).
  bool canOffer(OAuthProvider provider) =>
      _allowed(provider) &&
      _oauthSignIn != null &&
      _verifyOAuth != null &&
      _saveOAuth != null &&
      (provider.configured || (_ownClient != null && _saveOwnClient != null));

  /// Signs in with [provider] using this build's registration, or the
  /// user's own one; asks for that when there is none yet.
  Future<void> signInWithAny(
    OAuthProvider provider, {
    required String email,
    String? displayName,
  }) async {
    _remember(email, displayName);
    if (!_allowed(provider)) {
      return startGmail(email: email, displayName: displayName);
    }
    if (provider.configured || _ownClient == null || _saveOwnClient == null) {
      return signInWith(provider, email: email, displayName: displayName);
    }
    final own = await _ownClient(provider.id);
    if (own == null) return _set(EnteringOwnClient(provider));
    return signInWith(
      provider.withRegistration(own),
      email: email,
      displayName: displayName,
    );
  }

  /// Shows the form for the user's own registration with [provider].
  void enterOwnClient(
    OAuthProvider provider, {
    required String email,
    String? displayName,
  }) {
    _remember(email, displayName);
    if (!_allowed(provider)) {
      unawaited(startGmail(email: email, displayName: displayName));
      return;
    }
    _set(EnteringOwnClient(provider));
  }

  /// Saves the user's own registration and signs in with it.
  Future<void> useOwnClient(
    OAuthProvider provider,
    OAuthRegistration registration,
  ) async {
    if (registration.problemFor(provider) case final problem?) {
      return _set(EnteringOwnClient(provider, error: problem));
    }
    await _saveOwnClient!(provider.id, registration);
    return signInWith(
      provider.withRegistration(registration),
      email: _email,
      displayName: _displayName,
    );
  }

  /// Google sign-in only where this build offers it.
  bool _allowed(OAuthProvider provider) =>
      googleSignIn || provider.id != OAuthProvider.google.id;

  void _remember(String email, String? displayName) {
    _email = email.trim();
    final name = displayName?.trim() ?? '';
    _displayName = name.isEmpty ? null : name;
  }

  /// The provider an address must sign in with, if any (whether or not
  /// this build can).
  final OAuthProvider? Function(String email) providerFor;

  /// The sign-in a domain hosted with [MailHost] needs, if any.
  final OAuthProvider? Function(MailHost host) hostedProvider;

  static OAuthProvider? defaultHostedProvider(MailHost host) => switch (host) {
    MailHost.microsoft365 => OAuthProvider.microsoft,
    MailHost.google => null,
  };

  static OAuthProvider? defaultProviderFor(String email) {
    final at = email.trim().lastIndexOf('@');
    return at < 0
        ? null
        : OAuthProvider.forDomain(email.trim().substring(at + 1));
  }

  /// Whether this build can sign in with [provider].
  bool canSignInWith(OAuthProvider provider) =>
      _allowed(provider) &&
      provider.configured &&
      _oauthSignIn != null &&
      _verifyOAuth != null &&
      _saveOAuth != null;

  /// Signs in on [provider]'s own page (the browser opens), checks the
  /// mail servers with the result, and saves the account. The app never
  /// sees the password.
  Future<void> signInWith(
    OAuthProvider provider, {
    required String email,
    String? displayName,
  }) async {
    _remember(email, displayName);
    if (!_allowed(provider)) {
      return startGmail(email: _email, displayName: _displayName);
    }
    if (!canSignInWith(provider)) {
      return _set(
        EnteringCredentials(
          error:
              '${provider.name} accounts need ${provider.name} sign-in, which this copy of '
              '$appName can\'t do yet.',
        ),
      );
    }
    _beforeSignIn = switch (_state) {
      EnteringOwnClient(:final provider) => EnteringOwnClient(provider),
      _ => const EnteringCredentials(),
    };
    _set(SigningIn(provider));
    final OAuthTokens tokens;
    try {
      // Renewals must later use the same registration.
      tokens = (await _browserSignIn.run(
        provider,
        _email,
      )).issuedTo(provider.ownRegistration);
    } on SignInCancelled {
      // Cancelled while the browser was open: the late answer is dropped.
      return;
    } on OAuthException catch (e) {
      return _set(
        EnteringCredentials(
          error: switch (e.problem) {
            OAuthProblem.cancelled => 'Sign-in was cancelled.',
            OAuthProblem.network =>
              'Couldn\'t reach ${provider.name}. Check your connection.',
            _ when provider.ownRegistration != null =>
              '${provider.name} didn\'t complete the sign-in: ${e.message}. '
                  'Check your own client ID, or use an app password.',
            _ => '${provider.name} didn\'t complete the sign-in: ${e.message}',
          },
        ),
      );
    } on TimeoutException {
      return _set(
        const EnteringCredentials(error: 'Sign-in took too long. Try again.'),
      );
    }
    final settings = DiscoveredSettings(
      email: _email,
      imap: ServerCandidate(
        provider.imapHost,
        993,
        ConnectionSecurity.implicitTls,
      ),
      smtp: ServerCandidate(
        provider.smtpHost,
        provider.smtpPort,
        ConnectionSecurity.startTls,
      ),
      username: _email,
      source: DiscoverySource.manual,
    );
    final check = _startCheck(Verifying(settings), before: _beforeSignIn);
    final result = await _verifyOAuth!(settings, tokens.accessToken);
    if (check != _check) return;
    if (!result.succeeded) {
      return _set(
        EnteringCredentials(error: SetupText.problem(result, settings)),
      );
    }
    _set(Verifying(settings, saving: true));
    final Account account;
    try {
      account = await _saveOAuth!(
        settings,
        provider,
        tokens,
        displayName: _displayName,
      );
    } on Exception catch (e) {
      return _saveFailed(e);
    }
    _set(SetupDone(account));
  }

  /// Stops waiting for the browser sign-in and goes back to the step
  /// before it. A late answer is ignored and no account is added.
  void cancelSignIn() {
    if (_state is! SigningIn) return;
    _browserSignIn.cancel();
    _set(_beforeSignIn);
  }

  SetupState _beforeSignIn = const EnteringCredentials();

  // The running lookup or sign-in check; an older one's answer is dropped.
  int _check = 0;
  SetupState _beforeCheck = const EnteringCredentials();

  int _startCheck(SetupState running, {required SetupState before}) {
    _beforeCheck = before;
    final check = ++_check;
    _set(running);
    return check;
  }

  /// Stops waiting for the lookup or the sign-in check and goes back to the
  /// step before it. A late answer is ignored and no account is added.
  ///
  /// Too late once the check passed and the account is being saved.
  void cancelCheck() {
    final running = switch (_state) {
      Discovering() => true,
      Verifying(:final saving) => !saving,
      _ => false,
    };
    if (!running) return;
    _check++;
    // The first step asks for the password again.
    if (_beforeCheck is EnteringCredentials) _password = '';
    _set(_beforeCheck);
  }

  SetupState _state = const EnteringCredentials();
  String _email = '';
  String _password = '';
  String? _displayName;

  SetupState get state => _state;
  String get email => _email;

  /// Step 1: look for settings for [email].
  Future<void> start({
    required String email,
    required String password,
    String? displayName,
    required Future<bool> Function(String domain) askMozillaConsent,
  }) async {
    _remember(email, displayName);
    _password = _normalized(password);
    // Gmail: the guide, with no lookup. A code already typed is checked
    // straight away.
    if (KnownProvider.forEmail(_email) case final known?
        when known.needsAppPassword) {
      final code = AppPasswordCode.parse(_password);
      _password = '';
      return startGmail(email: _email, displayName: _displayName, code: code);
    }
    if (_password.isEmpty) {
      return _set(const EnteringCredentials(error: 'Enter your password.'));
    }

    final check = _startCheck(
      const Discovering(null),
      before: const EnteringCredentials(),
    );
    final DiscoveryResult result;
    try {
      result = await _discover(
        _email,
        // Cancelled: no question, and nothing sent to Mozilla.
        askMozillaConsent: (domain) async =>
            check == _check && await askMozillaConsent(domain),
        onStep: (s) {
          if (check == _check) _set(Discovering(s));
        },
      );
    } on ArgumentError {
      if (check != _check) return;
      return _set(
        const EnteringCredentials(
          error: 'That doesn\'t look like an email address $appName can use.',
        ),
      );
    }
    if (check != _check) return;
    // Microsoft 365 refuses passwords from mail apps: sign in instead.
    if (result.host case final host?) {
      if (hostedProvider(host) case final provider?) {
        _password = '';
        return signInWith(provider, email: _email, displayName: _displayName);
      }
    }
    final found = result.settings;
    // Google Workspace: Gmail's servers, so the same guide. The password
    // typed is most likely the Google password, which Gmail refuses: it
    // is dropped unless it is an app password already.
    if (result.host == MailHost.google ||
        (found != null && KnownProvider.gmail.serves(found))) {
      final code = AppPasswordCode.parse(_password);
      _password = '';
      return startGmail(
        email: _email,
        displayName: _displayName,
        settings: found,
        workspace: true,
        code: code,
      );
    }
    if (found != null) return _set(ReviewingSettings(found));
    _set(
      EditingSettings(
        notice: result.oauthOnly
            ? 'Your provider only allows sign-in through its own web page (OAuth), which $appName doesn\'t support yet.'
            : '$appName couldn\'t find the settings automatically. Your provider\'s help pages list them.',
      ),
    );
  }

  String _normalized(String password) =>
      KnownProvider.forEmail(_email)?.normalizePassword(password) ?? password;

  /// Drops a refused password; the settings and name stay.
  void enterPasswordAgain(
    DiscoveredSettings settings, {
    bool appPassword = false,
  }) {
    _password = '';
    _set(EnteringPassword(settings, appPassword: appPassword));
  }

  /// Checks [settings] again with a newly typed password.
  Future<void> usePassword(DiscoveredSettings settings, String password) {
    _password = _normalized(password);
    return useSettings(settings);
  }

  /// The user confirmed the found settings (or typed them).
  Future<void> useSettings(DiscoveredSettings settings) async {
    // Dropped above, then settings edited: ask before any check.
    if (_password.isEmpty) {
      final known = KnownProvider.forEmail(_email);
      return _set(
        EnteringPassword(
          settings,
          appPassword: known?.needsAppPassword ?? false,
        ),
      );
    }
    final check = _startCheck(
      Verifying(settings),
      before: switch (_state) {
        // With what was typed there.
        EditingSettings(:final notice) => EditingSettings(
          prefill: settings,
          notice: notice,
        ),
        final step => step,
      },
    );
    final result = await _verify(settings, _password);
    if (check != _check) return;
    if (!result.succeeded) {
      final hostingServer = await _hostingServer(settings, result);
      if (check != _check) return;
      return _set(
        VerificationFailed(settings, result, hostingServer: hostingServer),
      );
    }
    _set(Verifying(settings, saving: true));
    final Account account;
    try {
      account = await _save(settings, _password, displayName: _displayName);
    } on Exception catch (e) {
      return _saveFailed(e);
    } finally {
      _password = '';
    }
    _set(SetupDone(account));
  }

  /// The shared hosting server's own name after a host name mismatch,
  /// never switched to without the user's say-so.
  Future<String?> _hostingServer(
    DiscoveredSettings settings,
    VerificationResult result,
  ) async {
    final find = _findHostingServer;
    if (find == null || result.tlsFailure != TlsFailure.hostnameMismatch) {
      return null;
    }
    try {
      return await find(settings, result);
    } on Object {
      return null;
    }
  }

  /// Try again with the host the certificate is valid for.
  Future<void> useSuggestedHost(
    DiscoveredSettings settings,
    ServerRole role,
    String host,
  ) {
    ServerCandidate swap(ServerCandidate c) =>
        ServerCandidate(host, c.port, c.security);
    // When both servers share the failing host name, fix both.
    final sameHost = settings.imap.host == settings.smtp.host;
    final fixImap = role == ServerRole.imap || sameHost;
    final fixSmtp = role == ServerRole.smtp || sameHost;
    return useSettings(
      DiscoveredSettings(
        email: settings.email,
        imap: fixImap ? swap(settings.imap) : settings.imap,
        smtp: fixSmtp ? swap(settings.smtp) : settings.smtp,
        username: settings.username,
        source: DiscoverySource.manual,
      ),
    );
  }

  void editSettings([DiscoveredSettings? prefill]) =>
      _set(EditingSettings(prefill: prefill));

  /// The guided Gmail setup for [email]: an app password, step by step.
  /// [settings] are Gmail's built-in ones unless found for a Workspace
  /// domain. With [code] (an app password already typed) it checks it
  /// straight away.
  Future<void> startGmail({
    required String email,
    String? displayName,
    DiscoveredSettings? settings,
    bool workspace = false,
    String? code,
    String? notice,
  }) async {
    _remember(email, displayName);
    _password = '';
    final guide = GmailGuide(
      email: _email,
      settings: settings ?? KnownProvider.gmail.settingsFor(_email),
      workspace: workspace,
      notice: notice,
      code: code ?? '',
      connect: _connectGmail,
      readClipboard: _readClipboard,
      clearClipboard: _clearClipboard,
    );
    _set(SettingUpGmail(guide));
    if (code != null) await guide.connect();
  }

  /// The guide's step 4: checks the app password with Gmail and saves the
  /// account.
  Future<VerificationResult> _connectGmail(String code) async {
    final guide = (_state as SettingUpGmail).guide;
    final result = await _verify(guide.settings, code);
    if (!result.succeeded) return result;
    final Account account;
    try {
      account = await _save(guide.settings, code, displayName: _displayName);
    } on Exception catch (e) {
      _saveFailed(e);
      scheduleMicrotask(guide.dispose);
      // The guide stops waiting; the form shows why.
      rethrow;
    }
    _set(SetupDone(account));
    // Gone from the screen with the step after this one.
    scheduleMicrotask(guide.dispose);
    return result;
  }

  /// "Advanced" in the guide: Gmail's server settings in the form, with
  /// the code entered so far as the password.
  void editGmailSettings() {
    if (_state case SettingUpGmail(:final guide)) {
      _password = guide.normalizedCode ?? guide.code.trim();
      _set(EditingSettings(prefill: guide.settings));
      guide.dispose();
    }
  }

  /// Back to the first step (the password is forgotten).
  void restart() {
    _password = '';
    if (_state case SettingUpGmail(:final guide)) guide.dispose();
    _set(const EnteringCredentials());
  }

  /// Back to the form with why the checked account couldn't be saved.
  void _saveFailed(Exception error) => _set(
    EnteringCredentials(
      error: error is DuplicateAccountException
          ? 'This account is already added.'
          : problemText('Couldn\'t save the account.', error),
    ),
  );

  void _set(SetupState state) {
    _state = state;
    notifyListeners();
  }
}
