// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';
import 'package:mail_ai/mail_ai.dart';

import '../../../app/app.dart' show appName;
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/page_scaffold.dart';
import '../../../core/widgets/ui/ui.dart';
import '../../../services/ai_assistant.dart';
import '../../reader/state/summaries.dart';
import 'ai_default_model_dialog.dart';
import 'ai_feature_tiles.dart';
import 'ai_prices_page.dart';
import 'ai_provider_dialog.dart';
import 'ai_provider_tile.dart';
import 'ai_usage_tiles.dart';

/// "AI assistant (your own key)": the providers and keys, the model
/// features use, each feature's switch, this month's use and cost, the
/// monthly limit and prices, and what is sent where.
final class AiSettingsPage extends StatelessWidget {
  const AiSettingsPage({super.key, required this.ai, this.summaries});

  final AiAssistant ai;

  /// For "Forget saved summaries".
  final MessageSummaries? summaries;

  /// "Forget saved summaries", once the user says so: each one costs AI
  /// use to make again.
  Future<void> _forgetSummaries(BuildContext context, int kept) async {
    final sure = await confirmDialog(
      context,
      title: kept == 1
          ? 'Forget 1 saved summary?'
          : 'Forget $kept saved summaries?',
      message:
          'Making them again sends those emails to your AI provider again, '
          'which uses your AI credit.',
      confirm: 'Forget',
      destructive: true,
    );
    if (!sure) return;
    summaries!.forgetAll();
    ai.changes.value++;
  }

  @override
  Widget build(BuildContext context) => PageScaffold(
    title: 'AI assistant',
    boundBody: true,
    body: ValueListenableBuilder(
      valueListenable: ai.changes,
      builder: (context, _, _) {
        final configured = ai.providerSettings.configured;
        final kept = summaries?.savedCount ?? 0;
        return ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: Text(
                'Optional, and off until you turn it on. $appName has no '
                'server: with your own key, the email you ask about goes '
                'straight from this device to the provider you choose. '
                'Nothing reaches us.',
              ),
            ),
            const _Heading('Providers'),
            for (final kind in configured) AiProviderTile(ai: ai, kind: kind),
            ListTile(
              key: const ValueKey('ai-add-provider'),
              leading: const Icon(AppIcons.add),
              title: Text(
                configured.isEmpty ? 'Add your key' : 'Add another provider',
              ),
              subtitle: const Text(
                'Claude, GPT, Meta Muse, Gemini, or any OpenAI-compatible '
                'endpoint, such as a model on your own computer',
              ),
              onTap: () => AiProviderDialog.show(context, ai),
            ),
            if (configured.isNotEmpty) ...[
              const _Heading('Model'),
              AiDefaultModelTile(ai: ai),
            ],
            const _Heading('Features'),
            for (final feature in AiFeatures.all)
              if (aiFeatureTiles[feature.id] case final tile?) tile(ai),
            if (kept > 0)
              ListTile(
                key: const ValueKey('ai-forget-summaries'),
                leading: const Icon(AppIcons.delete),
                title: const Text('Forget saved summaries'),
                subtitle: Text(
                  '$kept kept on this device, so they aren\'t sent again',
                ),
                onTap: () => _forgetSummaries(context, kept),
              ),
            const _Heading('Use and cost'),
            AiUsageSummary(ai: ai),
            AiMonthlyLimitTile(ai: ai),
            ListTile(
              key: const ValueKey('ai-prices'),
              leading: const Icon(AppIcons.bill),
              title: const Text('Prices'),
              subtitle: const Text(
                'What each model costs, per million tokens, to work out '
                'the cost. Anthropic\'s are filled in.',
              ),
              trailing: const Icon(AppIcons.chevron),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => AiPricesPage(ai: ai)),
              ),
            ),
            const _Heading('What is sent where'),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                'Only when you use a feature, and only what that feature '
                'needs, such as the email you ask to summarise. It goes '
                'from this device straight to the provider you chose, with '
                'your key. Each feature asks once before it first sends '
                'anything.\n\n'
                'Your keys stay in this device\'s keychain and are never '
                'synced. Results are kept on this device only.\n\n'
                'The provider\'s own terms and privacy policy apply to '
                'what it receives: some keep requests for a while, for '
                'example to check for abuse. A model on your own computer '
                'or network keeps everything with you.',
              ),
            ),
          ],
        );
      },
    ),
  );
}

final class _Heading extends StatelessWidget {
  const _Heading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
      child: Semantics(
        header: true,
        child: Text(
          text,
          style: theme.textTheme.titleSmall?.copyWith(
            color: theme.colorScheme.primary,
          ),
        ),
      ),
    );
  }
}
