// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_setup/mail_setup.dart';

import '../../../app/app.dart' show appName;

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

  static String source(DiscoveredSettings s) => switch (s.source) {
    // Named by DNS: not called secure beside the caution.
    DiscoverySource.httpsAutoconfig when s.mailHostDomain != null =>
      'from your domain\'s mail host',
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
    // The file came over HTTPS, the name of its host didn't.
    SetupWarning.unauthenticatedSource
        when s.source == DiscoverySource.httpsAutoconfig =>
      'Your domain\'s mail records led to these settings, and someone on your network could have changed '
          'those records. Check the server names below before continuing.',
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
