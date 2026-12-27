// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';
import 'package:mail_setup/mail_setup.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/ui/ui.dart';
import '../state/setup_controller.dart';

final class _ServerSummary extends StatelessWidget {
  const _ServerSummary({required this.label, required this.server});

  final String label;
  final ServerCandidate server;

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: const Icon(AppIcons.server),
    title: Text('$label: ${server.host}'),
    subtitle: Text(
      'Port ${server.port} · ${SetupText.security(server.security)}',
    ),
  );
}

final class SetupNotice extends StatelessWidget {
  const SetupNotice({super.key, required this.text, this.warning = false});

  final String text;
  final bool warning;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // Screen readers announce a warning as it appears.
    return Semantics(
      container: warning,
      liveRegion: warning,
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: warning ? scheme.errorContainer : scheme.secondaryContainer,
          borderRadius: BorderRadius.circular(CitusTokens.radiusCard),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              warning ? AppIcons.warning : AppIcons.info,
              color: warning
                  ? scheme.onErrorContainer
                  : scheme.onSecondaryContainer,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                text,
                style: TextStyle(
                  color: warning
                      ? scheme.onErrorContainer
                      : scheme.onSecondaryContainer,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

final class ReviewSettings extends StatelessWidget {
  const ReviewSettings({
    super.key,
    required this.settings,
    required this.onContinue,
    required this.onEdit,
  });

  final DiscoveredSettings settings;
  final VoidCallback onContinue;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text('Settings found', style: Theme.of(context).textTheme.headlineSmall),
      const SizedBox(height: 4),
      Text('For ${settings.email}, ${SetupText.source(settings)}.'),
      const SizedBox(height: 16),
      for (final warning in settings.warnings)
        SetupNotice(text: SetupText.warning(warning, settings), warning: true),
      _ServerSummary(label: 'Incoming (IMAP)', server: settings.imap),
      _ServerSummary(label: 'Outgoing (SMTP)', server: settings.smtp),
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(AppIcons.person),
        title: Text('User name: ${settings.username}'),
      ),
      const SizedBox(height: 16),
      CitusButton(
        onPressed: onContinue,
        child: Text(
          settings.needsConfirmation ? 'I\'ve checked, continue' : 'Continue',
        ),
      ),
      const SizedBox(height: 8),
      CitusButton(
        variant: CitusButtonVariant.outline,
        onPressed: onEdit,
        child: const Text('Edit settings'),
      ),
    ],
  );
}

final class SetupFailed extends StatelessWidget {
  const SetupFailed({
    super.key,
    required this.settings,
    required this.result,
    required this.onEdit,
    required this.onRestart,
    required this.onRetry,
    required this.onPasswordAgain,
    this.hostingServer,
    this.suggestedHost,
    this.onUseSuggested,
  });

  final DiscoveredSettings settings;
  final VerificationResult result;

  /// The shared hosting server's own (checked) name, if found.
  final String? hostingServer;

  /// The name [onUseSuggested] switches to.
  final String? suggestedHost;
  final VoidCallback onEdit;
  final VoidCallback onRestart;
  final VoidCallback onRetry;
  final VoidCallback onPasswordAgain;
  final VoidCallback? onUseSuggested;

  /// Problems that can pass without changing what was typed.
  bool get _retryable => switch (result.problem) {
    VerificationProblem.network ||
    VerificationProblem.busy ||
    VerificationProblem.webLoginRequired ||
    VerificationProblem.imapDisabled ||
    VerificationProblem.server ||
    null => true,
    VerificationProblem.credentials ||
    VerificationProblem.appPasswordRequired ||
    VerificationProblem.imapDisabledByAdmin ||
    VerificationProblem.certificate ||
    VerificationProblem.security => false,
  };

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        'Couldn\'t sign in',
        style: Theme.of(context).textTheme.headlineSmall,
      ),
      const SizedBox(height: 16),
      SetupNotice(
        text: SetupText.problem(result, settings, hostingServer: hostingServer),
        warning: true,
      ),
      if (onUseSuggested != null) ...[
        CitusButton(
          onPressed: onUseSuggested,
          child: Text(
            hostingServer != null
                ? 'Use $hostingServer'
                : 'Use $suggestedHost instead',
          ),
        ),
        const SizedBox(height: 8),
      ],
      if (_retryable) ...[
        CitusButton(onPressed: onRetry, child: const Text('Try again')),
        const SizedBox(height: 8),
      ],
      if (result.problem == VerificationProblem.appPasswordRequired)
        CitusButton(
          onPressed: onPasswordAgain,
          child: const Text('Enter an app password'),
        )
      else if (result.problem == VerificationProblem.credentials)
        CitusButton(
          onPressed: onPasswordAgain,
          child: const Text('Enter the password again'),
        )
      else
        CitusButton(
          variant: CitusButtonVariant.outline,
          onPressed: onRestart,
          child: const Text('Start over'),
        ),
      const SizedBox(height: 8),
      CitusButton(
        variant: CitusButtonVariant.outline,
        onPressed: onEdit,
        child: const Text('Edit settings'),
      ),
    ],
  );
}
