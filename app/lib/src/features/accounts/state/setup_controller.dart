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
import 'gmail_guide.dart';
import 'google_sign_in.dart';

/// Where the account setup flow is.
sealed class SetupState {
  const SetupState();
}

/// Waiting for email and password.
final class EnteringCredentials extends SetupState {
  const EnteringCredentials({this.error});

  final String? error;
}

/// Looking for settings.
final class Discovering extends SetupState {
  const Discovering(this.step);

  final DiscoveryStep? step;
}

/// Signing in on the provider's own page, in the browser.
final class SigningIn extends SetupState {
  const SigningIn(this.provider);

  final OAuthProvider provider;
}

/// This build has no registration with [provider]: the user can enter
/// their own ("bring your own client ID").
final class EnteringOwnClient extends SetupState {
  const EnteringOwnClient(this.provider, {this.error});

  final OAuthProvider provider;
  final String? error;
}

/// Settings found; the user confirms (always shown, so the user sees where
/// the password will go).
final class ReviewingSettings extends SetupState {
  const ReviewingSettings(this.settings);

  final DiscoveredSettings settings;
}

/// The user enters or edits settings by hand.
final class EditingSettings extends SetupState {
  const EditingSettings({this.prefill, this.notice});

  final DiscoveredSettings? prefill;

  /// Why the form is shown (e.g. nothing was found).
  final String? notice;
}

/// Logging in to check the settings.
final class Verifying extends SetupState {
  const Verifying(this.settings);

  final DiscoveredSettings settings;
}

/// The check failed.
final class VerificationFailed extends SetupState {
  const VerificationFailed(this.settings, this.result, {this.hostingServer});

  final DiscoveredSettings settings;
  final VerificationResult result;

  /// For a certificate issued to a shared hosting server: that server's
  /// own name, which its certificate is valid for (checked), to offer.
  final String? hostingServer;

  /// The host name to offer instead of the failing one, if any.
  String? get suggestedHost => hostingServer ?? result.suggestedHost;
}

/// A Gmail or Google Workspace address: the guided app password setup
/// instead of a password field and server settings.
final class SettingUpGmail extends SetupState {
  const SettingUpGmail(this.guide);

  final GmailGuide guide;
}

/// The account is saved.
final class SetupDone extends SetupState {
  const SetupDone(this.account);

  final Account account;
}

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

/// Signs in on a provider's page and returns the tokens.
typedef OAuthSignInFn = Future<OAuthTokens> Function(
  OAuthProvider provider,
  String email,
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
    _email = email.trim();
    final name = displayName?.trim() ?? '';
    _displayName = name.isEmpty ? null : name;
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
    final generation = ++_signInGeneration;
    _set(SigningIn(provider));
    final OAuthTokens tokens;
    try {
      // Renewals must later use the same registration.
      tokens = (await _oauthSignIn!(
        provider,
        _email,
      )).issuedTo(provider.ownRegistration);
    } on OAuthException catch (e) {
      if (generation != _signInGeneration) return;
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
      if (generation != _signInGeneration) return;
      return _set(
        const EnteringCredentials(error: 'Sign-in took too long. Try again.'),
      );
    }
    // Cancelled while the browser was open: the late answer is dropped.
    if (generation != _signInGeneration) return;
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
    _set(Verifying(settings));
    final result = await _verifyOAuth!(settings, tokens.accessToken);
    if (!result.succeeded) {
      return _set(
        EnteringCredentials(error: SetupText.problem(result, settings)),
      );
    }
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
    _signInGeneration++;
    _cancelOAuthSignIn?.call();
    _set(_beforeSignIn);
  }

  /// Bumped by each sign-in and by [cancelSignIn]; a stale one is dropped.
  int _signInGeneration = 0;
  SetupState _beforeSignIn = const EnteringCredentials();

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
    _email = email.trim();
    _password =
        KnownProvider.forEmail(_email)?.normalizePassword(password) ?? password;
    final name = displayName?.trim() ?? '';
    _displayName = name.isEmpty ? null : name;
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

    _set(const Discovering(null));
    final DiscoveryResult result;
    try {
      result = await _discover(
        _email,
        askMozillaConsent: askMozillaConsent,
        onStep: (s) => _set(Discovering(s)),
      );
    } on ArgumentError {
      return _set(
        const EnteringCredentials(
          error: 'That doesn\'t look like an email address $appName can use.',
        ),
      );
    }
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

  /// The user confirmed the found settings (or typed them).
  Future<void> useSettings(DiscoveredSettings settings) async {
    _set(Verifying(settings));
    final result = await _verify(settings, _password);
    if (!result.succeeded) {
      return _set(
        VerificationFailed(
          settings,
          result,
          hostingServer: await _hostingServer(settings, result),
        ),
      );
    }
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

/// User-facing wording for setup, in one place.
abstract final class SetupText {
  static String step(DiscoveryStep? step) => switch (step) {
    null => 'Starting…',
    DiscoveryStep.providerFileSecure =>
      'Asking your provider for its settings…',
    DiscoveryStep.mozillaDatabase => 'Checking Mozilla\'s database…',
    DiscoveryStep.dnsRecords => 'Checking your domain\'s mail records…',
    DiscoveryStep.mailHostProviderFile =>
      'Asking your domain\'s mail host for its settings…',
    DiscoveryStep.providerFileUnencrypted =>
      'Trying your provider\'s settings file…',
    DiscoveryStep.dnsService => 'Checking your domain\'s service records…',
    DiscoveryStep.probing => 'Trying common server names…',
    DiscoveryStep.autodiscover => 'Asking your domain\'s Exchange server…',
  };

  static String source(DiscoverySource source) => switch (source) {
    DiscoverySource.httpsAutoconfig => 'from your provider (secure connection)',
    DiscoverySource.dnsSrv => 'from your domain\'s DNS records',
    DiscoverySource.httpAutoconfig => 'from your provider\'s settings file',
    DiscoverySource.probed => 'by trying common server names',
    DiscoverySource.mozillaDatabase => 'from Mozilla\'s database',
    DiscoverySource.autodiscover => 'from your domain\'s Exchange server',
    DiscoverySource.builtIn => 'built into $appName',
    DiscoverySource.mailHost =>
      'from your domain\'s mail records (hosted by Google)',
    DiscoverySource.manual => 'entered by you',
  };

  static String warning(
    SetupWarning warning,
    DiscoveredSettings s,
  ) => switch (warning) {
    SetupWarning.unauthenticatedSource =>
      'These settings came over an unencrypted connection, so someone on your network could have changed '
          'them. Check the server names below before continuing.',
    SetupWarning.serverOutsideDomain =>
      'A server isn\'t part of ${s.domain}. Your password will be sent to it. Continue only if your mail '
          'is hosted there.',
  };

  static String security(ConnectionSecurity security) => switch (security) {
    ConnectionSecurity.implicitTls => 'Encrypted (TLS)',
    ConnectionSecurity.startTls => 'Encrypted (STARTTLS)',
  };

  /// An address as people read it: no scheme.
  static String _shortUrl(String url) => url.replaceFirst('https://', '');

  static String _hostnameMismatch(
    VerificationResult r,
    ServerCandidate server,
    String? hostingServer,
  ) {
    final issuedTo =
        r.certificate?.commonName ??
        r.certificate?.names.firstOrNull ??
        'a different name';
    final problem =
        'The certificate of ${server.host} is for $issuedTo, so $appName '
        'can\'t be sure it\'s the right server.';
    if (hostingServer != null) {
      return '$problem Your mail is hosted on $hostingServer, and its '
          'certificate is valid for that name.';
    }
    return '$problem Shared hosting often uses its own server name for '
        'mail. Your host\'s control panel shows it (in cPanel: Email '
        'Accounts → Connect Devices).';
  }

  /// Why setup couldn't sign in. [hostingServer] is a checked name of the
  /// shared hosting server, when one was found.
  static String problem(
    VerificationResult r,
    DiscoveredSettings s, {
    String? hostingServer,
  }) {
    final server = r.role == ServerRole.smtp ? s.smtp : s.imap;
    final kind = r.role == ServerRole.smtp
        ? 'outgoing (SMTP)'
        : 'incoming (IMAP)';
    final known =
        KnownProvider.forImapHost(s.imap.host) ??
        KnownProvider.forEmail(s.email);
    return switch (r.problem) {
      VerificationProblem.credentials when known?.needsAppPassword ?? false =>
        '${known!.name} didn\'t accept the app password. Check that you copied all of it, or '
            'create a new one at ${_shortUrl(known.appPasswordUrl!)}.',
      VerificationProblem.credentials =>
        'The $kind server didn\'t accept the user name or password.',
      VerificationProblem.appPasswordRequired =>
        '${known?.name ?? 'Your provider'} doesn\'t let mail apps use your account password. '
            'Create an app password${known?.appPasswordUrl == null ? '' : ' at ${_shortUrl(known!.appPasswordUrl!)}'} '
            'and enter it instead.',
      VerificationProblem.imapDisabled =>
        'Email apps (IMAP) are turned off for this account. Turn IMAP on in '
            'your mail settings on the web, then try again.',
      VerificationProblem.imapDisabledByAdmin =>
        'Your organisation has turned off email apps (IMAP) for this account. '
            'Ask your administrator to turn on IMAP access.',
      VerificationProblem.webLoginRequired =>
        '${known?.name ?? 'Your provider'} wants you to sign in on its website once '
            'before an email app can connect. Sign in there, then try again.',
      VerificationProblem.busy =>
        'The $kind server is busy, or saw too many tries. Wait a few minutes, '
            'then try again.',
      VerificationProblem.certificate => switch (r.tlsFailure) {
        TlsFailure.hostnameMismatch => _hostnameMismatch(
          r,
          server,
          hostingServer,
        ),
        TlsFailure.expired =>
          'The certificate of ${server.host} expired'
              '${r.certificate == null ? '' : ' on ${r.certificate!.validUntil.toLocal().toString().split(' ').first}'}.',
        _ =>
          'The certificate of ${server.host} isn\'t from an authority your device trusts.',
      },
      VerificationProblem.security =>
        '${server.host} doesn\'t offer an encrypted connection, so $appName won\'t connect to it.',
      VerificationProblem.network =>
        'Couldn\'t reach ${server.host}:${server.port}. Check the name and your connection.',
      VerificationProblem.server ||
      null => 'The $kind server answered unexpectedly. (${r.message})',
    };
  }
}
