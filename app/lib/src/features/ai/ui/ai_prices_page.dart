// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';
import 'package:mail_ai/mail_ai.dart';

import '../../../core/widgets/page_scaffold.dart';
import '../../../services/ai_assistant.dart';
import 'ai_numbers_dialog.dart';

/// What each model costs, per million tokens sent and received: the
/// models the user set up or used, Anthropic's filled in.
final class AiPricesPage extends StatelessWidget {
  const AiPricesPage({super.key, required this.ai});

  final AiAssistant ai;

  /// The highest price per million tokens that can be typed.
  static const maxPrice = 10000.0;

  List<(AiProviderKind, String)> _models() {
    final seen = <String>{};
    return [
      for (final kind in AiProviderKind.values) ...[
        if (ai.providerSettings.isConfigured(kind) ||
            kind == AiProviderKind.claude)
          for (final m in ai.knownModels(kind))
            if (seen.add('${kind.id}/$m')) (kind, m),
      ],
      for (final e in ai.ledger.spend(ai.prices).entries)
        if (seen.add('${e.provider.id}/${e.model}')) (e.provider, e.model),
    ];
  }

  @override
  Widget build(BuildContext context) => PageScaffold(
    title: 'Prices',
    body: ValueListenableBuilder(
      valueListenable: ai.changes,
      builder: (context, _, _) => ListView(
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Text(
              'In US dollars per million tokens (a token is about four '
              'letters), sent / received. Check your provider\'s price '
              'list; tap a model to change its price.',
            ),
          ),
          for (final (kind, model) in _models())
            ListTile(
              key: ValueKey('ai-price-${kind.id}/$model'),
              title: Text(model),
              subtitle: Text(
                '${kind.label}: ${switch (ai.prices.price(kind, model)) {
                  final p? => '\$${_number(p.inputPerMillion)} / '
                      '\$${_number(p.outputPerMillion)}'
                      '${ai.prices.isOwn(kind, model) ? ' (yours)' : ''}',
                  null => 'unknown',
                }}',
              ),
              onTap: () => _edit(context, kind, model),
            ),
        ],
      ),
    ),
  );

  static String _number(double n) => AiNumbersDialog.number(n);

  Future<void> _edit(
    BuildContext context,
    AiProviderKind kind,
    String model,
  ) async {
    final price = ai.prices.price(kind, model);
    final result = await showDialog<AiNumbers>(
      context: context,
      builder: (_) => AiNumbersDialog(
        title: model,
        fields: [
          ('Per million tokens sent', price?.inputPerMillion),
          ('Per million tokens received', price?.outputPerMillion),
        ],
        max: AiPricesPage.maxPrice,
        canReset: ai.prices.isOwn(kind, model),
      ),
    );
    switch (result) {
      case null:
        return;
      case (reset: true, values: _):
        ai.setPrice(kind, model, null);
      case (reset: false, values: [final a?, final b?]):
        ai.setPrice(kind, model, AiPrice(a, b));
      default:
        return;
    }
  }
}
