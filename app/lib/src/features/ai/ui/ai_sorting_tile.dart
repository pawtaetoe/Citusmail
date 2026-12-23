// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';
import 'package:mail_ai/mail_ai.dart';

import '../../../core/widgets/ui/ui.dart';
import '../../../services/ai_assistant.dart';
import '../../../services/ai_sorter.dart';
import '../../settings/ui/setting_group.dart' show SettingExplained;

/// "Sorting backup" in Settings: its switch, how many emails at most each
/// time mail is checked, and the last problem. As it runs by itself
/// (not when the user asks), turning it on first asks the user to agree
/// to what is sent, and where.
final class AiSortingTile extends StatelessWidget {
  const AiSortingTile({super.key, required this.ai});

  final AiAssistant ai;

  static const feature = AiFeatures.sorting;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: ai.changes,
    builder: (context, _, _) {
      final sorter = AiSorter.of(ai);
      final choice = ai.features.choiceFor(feature.id);
      final ready =
          choice != null && ai.providerSettings.isConfigured(choice.provider);
      final on = ready && ai.features.isOn(feature.id);
      final to = switch (choice) {
        final c? when ready => c.provider.company ?? 'your own endpoint',
        _ => 'the provider you choose',
      };
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SwitchListTile(
            key: ValueKey('ai-feature-${feature.id}'),
            title: Text(feature.title),
            subtitle: SettingExplained(
              about: feature.title,
              ready ? feature.sentence : 'Add a provider and key first, above.',
              more:
                  'After new mail comes, it sends ${feature.sends} to $to, '
                  'with your key. Nothing else from your mailbox is sent. '
                  'The assistant can only choose a section: it cannot '
                  'reply, delete or move anything else. Each email is '
                  'asked about once, and only if it came in the last day.',
            ),
            value: on,
            onChanged: ready ? (value) => _turn(context, value) : null,
          ),
          if (on && sorter != null) ...[
            _Agreement(
              ai: ai,
              choice: choice,
              baseUrl: ai.providerSettings.baseUrl(choice.provider),
            ),
            ListTile(
              title: const Text('At most, each time mail is checked'),
              trailing: CitusSelect<int>(
                key: const ValueKey('ai-sorting-per-sync'),
                value: AiSorter.perSyncChoices.contains(sorter.perSync)
                    ? sorter.perSync
                    : AiSorter.defaultPerSync,
                options: [
                  for (final n in AiSorter.perSyncChoices)
                    CitusSelectOption(n, '$n emails'),
                ],
                onChanged: (n) => sorter.perSync = n,
              ),
            ),
            ValueListenableBuilder(
              valueListenable: sorter.problem,
              builder: (context, problem, _) => problem == null
                  ? const SizedBox.shrink()
                  : ListTile(
                      key: const ValueKey('ai-sorting-problem'),
                      title: const Text('Last time, it could not sort'),
                      subtitle: Text(problem),
                    ),
            ),
          ],
        ],
      );
    },
  );

  Future<void> _turn(BuildContext context, bool value) async {
    if (!value) {
      ai.setOn(feature.id, false);
      return;
    }
    ai.setOn(feature.id, true);
    final provider = await ai.providerFor(feature.id);
    if (provider == null || !provider.needsConfirmation) return;
    if (!context.mounted) return;
    final agreed = await confirm(context, ai, provider);
    if (!agreed) ai.setOn(feature.id, false);
  }

  /// Asks once whether new mail may be sent to [provider]'s recipient;
  /// records the answer. Returns whether the user agreed.
  static Future<bool> confirm(
    BuildContext context,
    AiAssistant ai,
    AiFeatureProvider provider,
  ) async {
    final agreed = await showDialog<bool>(
      context: context,
      builder: (context) => CitusDialog(
        title: Text('Send new mail to ${provider.recipient}?'),
        description:
            'Sorting backup works by itself, after new mail comes. It sends '
            '${feature.sends} to ${provider.recipient}, with your key. '
            'Nothing else from your mailbox is sent.',
        actions: [
          CitusButton(
            variant: CitusButtonVariant.outline,
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Not now'),
          ),
          CitusButton(
            key: const ValueKey('ai-sorting-agree'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Turn on'),
          ),
        ],
      ),
    );
    if (agreed ?? false) {
      provider.confirm();
      // Settings show it, and what came meanwhile is sorted.
      ai.changes.value++;
      AiSorter.of(ai)?.request();
      return true;
    }
    return false;
  }
}

/// On, but not agreed to for the provider in use (it was changed): says
/// so, with a button to agree. Nothing is sent until then.
///
/// The provider is looked up (a keychain read) once, and again only when
/// [choice] or [baseUrl] changes, not on every rebuild of the settings.
final class _Agreement extends StatefulWidget {
  const _Agreement({required this.ai, required this.choice, this.baseUrl});

  final AiAssistant ai;
  final AiChoice choice;

  /// A custom endpoint's address: the recipient asked about.
  final Uri? baseUrl;

  @override
  State<_Agreement> createState() => _AgreementState();
}

final class _AgreementState extends State<_Agreement> {
  late Future<AiFeatureProvider?> _provider = _lookUp();

  Future<AiFeatureProvider?> _lookUp() =>
      widget.ai.providerFor(AiSortingTile.feature.id);

  @override
  void didUpdateWidget(_Agreement old) {
    super.didUpdateWidget(old);
    if (old.ai != widget.ai ||
        old.choice != widget.choice ||
        old.baseUrl != widget.baseUrl) {
      _provider = _lookUp();
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _provider,
    builder: (context, snapshot) {
      final provider = snapshot.data;
      if (provider == null || !provider.needsConfirmation) {
        return const SizedBox.shrink();
      }
      return ListTile(
        key: const ValueKey('ai-sorting-waiting'),
        title: Text('Waiting for your OK to send to ${provider.recipient}'),
        trailing: CitusButton(
          variant: CitusButtonVariant.link,
          onPressed: () => AiSortingTile.confirm(context, widget.ai, provider),
          child: const Text('Review'),
        ),
      );
    },
  );
}
