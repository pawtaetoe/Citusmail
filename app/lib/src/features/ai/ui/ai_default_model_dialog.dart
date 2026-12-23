// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';
import 'package:mail_ai/mail_ai.dart';

import '../../../core/state/validation.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/ui/ui.dart';
import '../../../services/ai_assistant.dart';

/// The provider and model features use unless one has its own.
final class AiDefaultModelTile extends StatelessWidget {
  const AiDefaultModelTile({super.key, required this.ai});

  final AiAssistant ai;

  @override
  Widget build(BuildContext context) {
    final choice = ai.features.defaultChoice;
    final ready =
        choice != null && ai.providerSettings.isConfigured(choice.provider);
    return ListTile(
      key: const ValueKey('ai-default-model'),
      leading: const Icon(AppIcons.model),
      title: const Text('Provider and model'),
      subtitle: Text(
        ready
            ? '${choice.provider.label}, ${choice.model}'
            : 'Not chosen yet: features stay off until you choose',
      ),
      trailing: const Icon(AppIcons.chevron),
      onTap: () => showDialog<void>(
        context: context,
        builder: (_) => AiDefaultModelDialog(ai: ai),
      ),
    );
  }
}

/// Picks the default provider and model, from the models the key can use
/// (or typed in, when the list can't be fetched).
final class AiDefaultModelDialog extends StatefulWidget {
  const AiDefaultModelDialog({super.key, required this.ai});

  final AiAssistant ai;

  @override
  State<AiDefaultModelDialog> createState() => _AiDefaultModelDialogState();
}

final class _AiDefaultModelDialogState extends State<AiDefaultModelDialog> {
  late AiProviderKind _kind;
  final _model = TextEditingController();
  List<AiModel>? _models;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final ai = widget.ai;
    final choice = ai.features.defaultChoice;
    final configured = ai.providerSettings.configured;
    _kind = choice != null && configured.contains(choice.provider)
        ? choice.provider
        : configured.first;
    if (choice?.provider == _kind) _model.text = choice!.model;
    _model.addListener(() => setState(() {}));
    _load();
  }

  @override
  void dispose() {
    _model.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _busy = true;
      _error = null;
      _models = null;
    });
    final kind = _kind;
    try {
      final models = await widget.ai.modelsOf(kind);
      if (!mounted || kind != _kind) return;
      setState(() {
        _busy = false;
        _models = models;
        if (_model.text.isEmpty) {
          _model.text =
              models.where((m) => m.id == kind.defaultModel).firstOrNull?.id ??
              models.firstOrNull?.id ??
              '';
        }
      });
    } on AiException catch (e) {
      if (!mounted || kind != _kind) return;
      setState(() {
        _busy = false;
        _models = const [];
        _error =
            '${e.explain(kind.company ?? 'The endpoint')} You can still type '
            'a model\'s name.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final ai = widget.ai;
    final models = _models ?? const <AiModel>[];
    return CitusDialog(
      title: const Text('Provider and model'),
      width: 440,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'What the features use. Larger models write better; smaller '
            'ones are faster and cost less.',
          ),
          const SizedBox(height: 16),
          CitusSelect<AiProviderKind>(
            key: const ValueKey('ai-default-provider'),
            variant: CitusSelectVariant.field,
            label: 'Provider',
            value: _kind,
            options: [
              for (final k in ai.providerSettings.configured)
                CitusSelectOption(k, k.label),
            ],
            onChanged: (k) {
              if (k == _kind) return;
              _kind = k;
              _model.clear();
              _load();
            },
          ),
          const SizedBox(height: 16),
          DropdownMenu<String>(
            key: const ValueKey('ai-default-model-menu'),
            controller: _model,
            expandedInsets: EdgeInsets.zero,
            label: const Text('Model'),
            errorText: _model.text.trim().isEmpty
                ? null
                : const ModelId()(_model.text).reason,
            menuHeight: 320,
            dropdownMenuEntries: [
              for (final m in models)
                DropdownMenuEntry(value: m.id, label: m.name),
            ],
            onSelected: (id) => _model.text = id ?? _model.text,
          ),
          if (_busy) ...[
            const SizedBox(height: 12),
            const LinearProgressIndicator(),
          ],
          if (_error case final error?) ...[
            const SizedBox(height: 12),
            Text(
              error,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
        ],
      ),
      actions: [
        CitusButton(
          variant: CitusButtonVariant.outline,
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        CitusButton(
          key: const ValueKey('ai-default-save'),
          onPressed: switch (const ModelId()(_model.text)) {
            Valid(:final value) => () {
              ai.setDefault(AiChoice(_kind, value));
              Navigator.pop(context);
            },
            Invalid() => null,
          },
          child: const Text('Use'),
        ),
      ],
    );
  }
}
