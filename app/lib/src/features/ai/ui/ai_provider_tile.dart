// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';
import 'package:mail_ai/mail_ai.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/ui/ui.dart';
import '../../../services/ai_assistant.dart';
import 'ai_provider_dialog.dart';

/// A provider that is set up: its key (only the end of it) or address,
/// and Remove.
final class AiProviderTile extends StatelessWidget {
  const AiProviderTile({super.key, required this.ai, required this.kind});

  final AiAssistant ai;
  final AiProviderKind kind;

  Future<void> _remove(BuildContext context) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => CitusDialog(
        title: Text('Remove ${kind.label}?'),
        description:
            'Its key is deleted from this device. Features that used it stop '
            'until you choose another provider.',
        actions: [
          CitusButton(
            variant: CitusButtonVariant.outline,
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          CitusButton(
            key: const ValueKey('ai-remove-confirm'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (yes == true) await ai.removeProvider(kind);
  }

  @override
  Widget build(BuildContext context) => AiMaskedKey(
    ai: ai,
    kind: kind,
    builder: (masked) {
      final address = kind == AiProviderKind.custom
          ? ai.providerSettings.baseUrl(kind)?.toString()
          : null;
      return ListTile(
        key: ValueKey('ai-provider-${kind.id}'),
        leading: const Icon(AppIcons.apiKey),
        title: Text(kind.label),
        subtitle: Text(
          [?address, masked == null ? 'No key' : 'Key $masked'].join('\n'),
        ),
        onTap: () => AiProviderDialog.show(context, ai, kind: kind),
        trailing: CitusButton.icon(
          key: ValueKey('ai-remove-${kind.id}'),
          tooltip: 'Remove ${kind.label}',
          icon: AppIcons.delete,
          onPressed: () => _remove(context),
        ),
      );
    },
  );
}

/// The end of [kind]'s key from the keychain, read again when settings
/// change, keeping the last one shown meanwhile (no flicker).
final class AiMaskedKey extends StatefulWidget {
  const AiMaskedKey({
    super.key,
    required this.ai,
    required this.kind,
    required this.builder,
  });

  final AiAssistant ai;
  final AiProviderKind kind;
  final Widget Function(String? masked) builder;

  @override
  State<AiMaskedKey> createState() => _AiMaskedKeyState();
}

final class _AiMaskedKeyState extends State<AiMaskedKey> {
  String? _masked;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(AiMaskedKey old) {
    super.didUpdateWidget(old);
    _load();
  }

  Future<void> _load() async {
    final masked = await widget.ai.maskedKey(widget.kind);
    if (mounted && masked != _masked) setState(() => _masked = masked);
  }

  @override
  Widget build(BuildContext context) => widget.builder(_masked);
}
