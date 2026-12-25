// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:mail_protocol/mail_protocol.dart';

import 'discovered_settings.dart';

/// Turns stored settings into an endpoint (tests point it at 127.0.0.1).
typedef EndpointResolver = ServerEndpoint Function(ServerCandidate candidate);

ServerEndpoint _direct(ServerCandidate c) => c.endpoint;

/// Whether a server answers, with a valid certificate, without logging in.
abstract interface class ServerAvailability {
  Future<bool> imapAvailable(ServerCandidate candidate);
  Future<bool> smtpAvailable(ServerCandidate candidate);
}

/// Checks that a server speaks IMAP or SMTP with a valid certificate,
/// without sending any credentials.
final class ServerProber implements ServerAvailability {
  const ServerProber({
    this.tls = const TlsSettings(),
    this.timeout = const Duration(seconds: 8),
    this.resolve = _direct,
  });

  final TlsSettings tls;
  final Duration timeout;
  final EndpointResolver resolve;

  @override
  Future<bool> imapAvailable(ServerCandidate candidate) async {
    try {
      final client = await ImapClient.connect(
        resolve(candidate),
        tls: tls,
        timeouts: ImapTimeouts(connect: timeout, command: timeout),
      );
      await client.close();
      return true;
    } on MailException {
      return false;
    }
  }

  @override
  Future<bool> smtpAvailable(ServerCandidate candidate) async {
    try {
      final client = await SmtpClient.connect(
        resolve(candidate),
        tls: tls,
        timeouts: SmtpTimeouts(connect: timeout, command: timeout),
      );
      await client.close();
      return true;
    } on MailException {
      return false;
    }
  }
}

/// Which server a verification problem is about.
enum ServerRole { imap, smtp }

/// What went wrong, in terms the setup screen can explain.
enum VerificationProblem {
  /// Wrong user name or password.
  credentials,

  /// The provider refuses the account's own password from mail apps and
  /// wants an app password (Gmail with 2-Step Verification).
  appPasswordRequired,

  /// The account has IMAP turned off in its own settings (older Gmail
  /// accounts: Settings → Forwarding and POP/IMAP).
  imapDisabled,

  /// IMAP is turned off for the whole domain by its administrator (a
  /// Google Workspace work or school account).
  imapDisabledByAdmin,

  /// The provider wants the user to sign in on its website once before a
  /// mail app may (Gmail after a sign-in it found unusual).
  webLoginRequired,

  /// The login was refused for now, not for its password: too many
  /// connections or attempts, or a passing problem at the provider.
  busy,

  /// The certificate is not valid for this host (see the certificate's
  /// name for a hint), expired, or not trusted.
  certificate,

  /// The server refused to go encrypted (no STARTTLS, or TLS too old).
  security,

  /// Could not reach the server.
  network,

  /// The server misbehaved.
  server,
}

/// The outcome of checking settings with a real login.
final class VerificationResult {
  const VerificationResult.success()
    : role = null,
      problem = null,
      message = null,
      tlsFailure = null,
      certificate = null;

  const VerificationResult.failure(
    ServerRole this.role,
    VerificationProblem this.problem,
    String this.message, {
    this.tlsFailure,
    this.certificate,
  });

  final ServerRole? role;
  final VerificationProblem? problem;

  /// Technical detail (no credentials).
  final String? message;
  final TlsFailure? tlsFailure;

  /// For certificate problems: what the server presented.
  final RejectedCertificate? certificate;

  bool get succeeded => problem == null;

  /// For a host name mismatch: a host name the certificate is valid for,
  /// when it is a concrete name (not a wildcard), to suggest to the user.
  String? get suggestedHost {
    final name = certificate?.commonName?.replaceFirst(RegExp(r'^DNS:'), '');
    if (tlsFailure != TlsFailure.hostnameMismatch ||
        name == null ||
        name.startsWith('*')) {
      return null;
    }
    return name;
  }
}

/// Checks discovered or typed settings with a real IMAP login and SMTP
/// authentication. Nothing is saved; nothing is sent.
final class AccountVerifier {
  const AccountVerifier({
    this.tls = const TlsSettings(),
    this.resolve = _direct,
  });

  final TlsSettings tls;
  final EndpointResolver resolve;

  /// Logs in with [password], or with [password] as an OAuth access
  /// token when [oauth] is set (SASL XOAUTH2).
  Future<VerificationResult> verify(
    DiscoveredSettings settings,
    String password, {
    bool oauth = false,
  }) async {
    final imapProblem = await _check(ServerRole.imap, () async {
      final imap = await ImapClient.connect(resolve(settings.imap), tls: tls);
      try {
        if (oauth) {
          await imap.loginOAuth(settings.username, password);
        } else {
          await imap.login(settings.username, password);
        }
      } finally {
        await imap.logout();
      }
    });
    if (imapProblem != null) return imapProblem;
    return await _check(ServerRole.smtp, () async {
          final smtp = await SmtpClient.connect(
            resolve(settings.smtp),
            tls: tls,
          );
          try {
            if (oauth) {
              await smtp.authenticateOAuth(settings.username, password);
            } else {
              await smtp.authenticate(settings.username, password);
            }
          } finally {
            await smtp.quit();
          }
        }) ??
        const VerificationResult.success();
  }

  /// What a refused login means, from the server's words. Gmail's
  /// replies are matched on a few telling words rather than whole
  /// sentences, so a reworded reply still lands in the right place:
  ///
  /// - "Application-specific password required" (IMAP `NO [ALERT]`, SMTP
  ///   `534 5.7.9 ... InvalidSecondFactor`): the account password was
  ///   used where an app password is needed. The text decides, not the
  ///   code: other servers use 5.7.9 for "mechanism too weak".
  /// - "Your account is not enabled for IMAP use" / "IMAP access is
  ///   disabled for your domain": IMAP is off, by the user or the admin.
  /// - "Please log in via your web browser" (IMAP `[ALERT]`, SMTP
  ///   `534 5.7.14`), "Web login required" (`[WEBALERT]`): Google wants a
  ///   sign-in on its website first.
  /// - `[AUTHENTICATIONFAILED] Invalid credentials`, `535 5.7.8 Username
  ///   and Password not accepted`: a wrong or revoked password.
  static VerificationProblem refusal(String text, {bool temporary = false}) {
    final t = text.toLowerCase();
    if (RegExp(r'application[- ]specific password|invalidsecondfactor')
        .hasMatch(t)) {
      return VerificationProblem.appPasswordRequired;
    }
    if (t.contains('imap') &&
        RegExp(r'not enabled|disabled|turned off|not allowed').hasMatch(t)) {
      return RegExp(r'domain|administrator|admin\b').hasMatch(t)
          ? VerificationProblem.imapDisabledByAdmin
          : VerificationProblem.imapDisabled;
    }
    if (RegExp(r'web ?browser|web ?login|webalert|5\.7\.14').hasMatch(t)) {
      return VerificationProblem.webLoginRequired;
    }
    if (temporary) return VerificationProblem.busy;
    return VerificationProblem.credentials;
  }

  static Future<VerificationResult?> _check(
    ServerRole role,
    Future<void> Function() action,
  ) async {
    try {
      await action();
      return null;
    } on ImapAuthenticationException catch (e) {
      return VerificationResult.failure(
        role,
        refusal(e.message, temporary: e.temporary),
        e.message,
      );
    } on SmtpAuthenticationException catch (e) {
      final reply = e.reply;
      return VerificationResult.failure(
        role,
        reply == null
            ? VerificationProblem.credentials
            // 4xx: refused for now (454 4.7.0 "Too many login attempts").
            : refusal(
                '${reply.enhancedCode ?? ''} ${reply.text}',
                temporary: reply.code >= 400 && reply.code < 500,
              ),
        e.message,
      );
    } on MailTlsException catch (e) {
      final problem = e.failure == TlsFailure.handshakeFailed
          ? VerificationProblem.security
          : VerificationProblem.certificate;
      return VerificationResult.failure(
        role,
        problem,
        e.message,
        tlsFailure: e.failure,
        certificate: e.certificate,
      );
    } on MailSecurityException catch (e) {
      return VerificationResult.failure(
        role,
        VerificationProblem.security,
        e.message,
      );
    } on MailConnectionException catch (e) {
      return VerificationResult.failure(
        role,
        VerificationProblem.network,
        e.message,
      );
    } on MailTimeoutException catch (e) {
      return VerificationResult.failure(
        role,
        VerificationProblem.network,
        e.message,
      );
    } on MailException catch (e) {
      return VerificationResult.failure(
        role,
        VerificationProblem.server,
        e.message,
      );
    }
  }
}
