// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';
import 'package:mail_ai/mail_ai.dart';

import '../../../core/state/validation.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/ui/ui.dart';
import '../../../services/ai_assistant.dart';

/// Adds a provider (or replaces its key): the key, the address for a
/// custom endpoint, "Test key" (which lists the models the key can use)
/// and the model to use. Saved only once the test worked.
final class AiProviderDialog extends StatefulWidget {
  const AiProviderDialog({super.key, required this.ai, this.kind});

  final AiAssistant ai;

  /// The provider to change; null to pick one.
  final AiProviderKind? kind;

  static Future<void> show(
    BuildContext context,
    AiAssistant ai, {
    AiProviderKind? kind,
  }) => showDialog<void>(
    context: context,
    builder: (_) => AiProviderDialog(ai: ai, kind: kind),
  );

  @override
  State<AiProviderDialog> createState() => _AiProviderDialogState();
}

final class _AiProviderDialogState extends State<AiProviderDialog> {
  late AiProviderKind _kind =
      widget.kind ??
      AiProviderKind.values.firstWhere(
        (k) => !widget.ai.providerSettings.isConfigured(k),
        orElse: () => AiProviderKind.claude,
      );
  final _key = TextEditingController();
  final _address = TextEditingController();
  final _model = TextEditingController();
  bool _showKey = false;
  bool _busy = false;
  String? _error;
  List<AiModel>? _models;

  @override
  void initState() {
    super.initState();
    if (widget.kind == AiProviderKind.custom) {
      _address.text =
          widget.ai.providerSettings
              .baseUrl(AiProviderKind.custom)
              ?.toString() ??
          '';
    }
  }

  @override
  void dispose() {
    _key.dispose();
    _address.dispose();
    _model.dispose();
    super.dispose();
  }

  void _changed() => setState(() {
    _models = null;
    _error = null;
  });

  /// A custom endpoint's address: https, or http on the user's own
  /// computer or network.
  static const _endpoint = WebAddress(
    httpOnLocalNetwork: true,
    reason:
        'Enter the endpoint\'s address, such as '
        'http://localhost:11434/v1 or https://openrouter.ai/api/v1.',
  );

  /// The key as typed: needed for every provider but a custom endpoint,
  /// whose keys may be short ("ollama").
  ApiKey get _keyRule => _kind.needsKey
      ? ApiKey(empty: 'Paste your ${_kind.company} API key first.')
      : const ApiKey(minLength: 1);

  /// The custom endpoint's address, or null if it isn't one.
  Uri? get _baseUrl => _kind == AiProviderKind.custom
      ? _endpoint(_address.text).valueOrNull
      : null;

  /// The reason to show under [field] as it is typed (nothing while it is
  /// empty: the Test key button says what is missing).
  static String? _typed(TextEditingController field, Validator<Object> rule) =>
      field.text.trim().isEmpty ? null : rule(field.text).reason;

  Future<void> _test() async {
    final address = _kind == AiProviderKind.custom
        ? _endpoint(_address.text)
        : const Valid<Uri?>(null);
    final key = _keyRule(_key.text);
    for (final (field, checked) in [(_address, address), (_key, key)]) {
      if (checked case Invalid(:final reason)) {
        // A field with text shows its own reason.
        if (field.text.trim().isEmpty) setState(() => _error = reason);
        return;
      }
    }
    setState(() {
      _busy = true;
      _error = null;
      _models = null;
    });
    try {
      final models = await widget.ai.testKey(
        _kind,
        key: key.valueOrNull,
        baseUrl: _baseUrl,
      );
      if (!mounted) return;
      final current = widget.ai.features.defaultChoice;
      final preferred = [
        if (current != null && current.provider == _kind) current.model,
        ?_kind.defaultModel,
      ];
      setState(() {
        _busy = false;
        _models = models;
        if (models.isEmpty) {
          _error = 'The key works, but it offers no models.';
        }
        _model.text =
            preferred
                .where((id) => models.any((m) => m.id == id))
                .firstOrNull ??
            models.firstOrNull?.id ??
            '';
      });
    } on AiException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.explain(_kind.company ?? _baseUrl?.host ?? 'The endpoint');
      });
    }
  }

  Future<void> _save() async {
    final String? model;
    switch (const ModelId()(_model.text)) {
      case Valid(:final value):
        model = value;
      case Invalid() when _model.text.trim().isEmpty:
        model = null;
      case Invalid(:final reason):
        return setState(() => _error = reason);
    }
    final ai = widget.ai;
    await ai.saveProvider(
      _kind,
      key: _keyRule(_key.text).valueOrNull,
      baseUrl: _baseUrl,
      model: model,
    );
    // The provider's key changed: its model is the one chosen here.
    if (model != null && ai.features.defaultChoice?.provider == _kind) {
      ai.setDefault(AiChoice(_kind, model));
    }
    if (mounted) Navigator.pop(context);
  }

  String get _keyHelp => switch (_kind) {
    AiProviderKind.claude =>
      'Create a key in your Anthropic Console account (API keys).',
    AiProviderKind.openai =>
      'Create a key in your OpenAI platform account (API keys).',
    AiProviderKind.meta =>
      'Create a key on Meta\'s developer site, dev.meta.ai (Model API).',
    AiProviderKind.google =>
      'Create a free key in Google AI Studio (aistudio.google.com, Get API '
          'key). The free tier has daily limits, and Google may use what '
          'you send on it to improve its products.',
    AiProviderKind.custom =>
      'Only if the endpoint needs one; a model on your own computer '
          'usually doesn\'t.',
  };

  @override
  Widget build(BuildContext context) {
    final models = _models;
    final colors = Theme.of(context).colorScheme;
    return CitusDialog(
      title: Text(
        widget.kind == null ? 'Add a provider' : 'Change ${_kind.label}',
      ),
      width: 460,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.kind == null)
            CitusSelect<AiProviderKind>(
              key: const ValueKey('ai-provider-kind'),
              variant: CitusSelectVariant.field,
              label: 'Provider',
              value: _kind,
              options: [
                for (final k in AiProviderKind.values)
                  CitusSelectOption(k, k.label),
              ],
              onChanged: _busy
                  ? null
                  : (k) {
                      _kind = k;
                      _model.clear();
                      _changed();
                    },
            ),
          if (_kind == AiProviderKind.custom) ...[
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('ai-address'),
              controller: _address,
              enabled: !_busy,
              autocorrect: false,
              enableSuggestions: false,
              keyboardType: TextInputType.url,
              onChanged: (_) => _changed(),
              decoration: InputDecoration(
                labelText: 'Endpoint address',
                hintText: 'https://openrouter.ai/api/v1',
                helperText:
                    'Secure https, or http only to your own computer or '
                    'network',
                errorText: _typed(_address, _endpoint),
                errorMaxLines: 3,
              ),
            ),
          ],
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('ai-key'),
            controller: _key,
            enabled: !_busy,
            obscureText: !_showKey,
            autocorrect: false,
            enableSuggestions: false,
            onChanged: (_) => _changed(),
            decoration: InputDecoration(
              labelText: _kind.needsKey ? 'API key' : 'API key (optional)',
              helperText: _keyHelp,
              helperMaxLines: 3,
              errorText: _typed(_key, _keyRule),
              errorMaxLines: 2,
              suffixIcon: IconButton(
                tooltip: _showKey ? 'Hide key' : 'Show key',
                icon: Icon(
                  _showKey ? AppIcons.hidePassword : AppIcons.showPassword,
                ),
                onPressed: () => setState(() => _showKey = !_showKey),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'The key stays in this device\'s keychain. Requests are paid '
            'from your account with the provider.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerLeft,
            child: CitusButton(
              key: const ValueKey('ai-test-key'),
              variant: CitusButtonVariant.outline,
              icon: AppIcons.apiKey,
              onPressed: _busy ? null : _test,
              child: const Text('Test key'),
            ),
          ),
          if (_busy) ...[
            const SizedBox(height: 12),
            const LinearProgressIndicator(),
          ],
          if (_error case final error?) ...[
            const SizedBox(height: 12),
            Text(error, style: TextStyle(color: colors.error)),
          ],
          if (models != null && models.isNotEmpty) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Icon(AppIcons.success, size: 18, color: colors.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'The key works: ${models.length} '
                    'model${models.length == 1 ? '' : 's'}.',
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            DropdownMenu<String>(
              key: const ValueKey('ai-model'),
              controller: _model,
              expandedInsets: EdgeInsets.zero,
              label: const Text('Model'),
              helperText:
                  'Larger models write better; smaller ones cost '
                  'less.',
              requestFocusOnTap: false,
              menuHeight: 320,
              dropdownMenuEntries: [
                for (final m in models)
                  DropdownMenuEntry(value: m.id, label: m.name),
              ],
              onSelected: (id) => setState(() => _model.text = id ?? ''),
            ),
          ],
        ],
      ),
      actions: [
        CitusButton(
          variant: CitusButtonVariant.outline,
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        CitusButton(
          key: const ValueKey('ai-save-provider'),
          onPressed: _busy || models == null || models.isEmpty ? null : _save,
          child: const Text('Save'),
        ),
      ],
    );
  }
}
