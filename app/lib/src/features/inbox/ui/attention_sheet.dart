// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';
import 'package:mail_store/mail_store.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/ui/ui.dart';
import '../../settings/ui/feature_settings.dart';

/// An account whose mail can't be checked, and why; [refused] when it
/// needs a new password or sign-in.
typedef FailedAccount = ({Account account, String problem, bool refused});

/// The accounts that need attention, each with its fix.
final class AttentionSheet extends StatelessWidget {
  const AttentionSheet({
    super.key,
    required this.failed,
    required this.onReconnect,
    required this.onRetry,
  });

  final List<FailedAccount> failed;
  final ValueChanged<Account> onReconnect;
  final VoidCallback onRetry;

  static Future<void> show(
    BuildContext context, {
    required List<FailedAccount> failed,
    required ValueChanged<Account> onReconnect,
    required VoidCallback onRetry,
  }) => showSettingsPanel(
    context,
    title: 'Accounts that need attention',
    children: [
      AttentionSheet(
        failed: failed,
        onReconnect: onReconnect,
        onRetry: onRetry,
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (:account, :problem, :refused) in failed)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              // The button goes below the address where room is short.
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 16,
                runSpacing: 8,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(account.email, style: theme.textTheme.titleSmall),
                      Text(
                        problem,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.error,
                        ),
                      ),
                    ],
                  ),
                  _fix(context, account, refused: refused),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _fix(BuildContext context, Account account, {required bool refused}) {
    final label = switch (refused) {
      true when account.usesOAuth => 'Sign in again',
      true => 'Update password',
      false => 'Try again',
    };
    return Semantics(
      label: '$label, ${account.email}',
      excludeSemantics: true,
      button: true,
      onTap: () => _run(context, account, refused: refused),
      child: CitusButton(
        size: CitusSize.sm,
        icon: refused ? AppIcons.signIn : AppIcons.retry,
        onPressed: () => _run(context, account, refused: refused),
        child: Text(label),
      ),
    );
  }

  void _run(BuildContext context, Account account, {required bool refused}) {
    Navigator.of(context).pop();
    refused ? onReconnect(account) : onRetry();
  }
}
