// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';

import '../../../app/app.dart' show appName;
import '../../../core/theme/app_icons.dart';
import '../../../services/ai_assistant.dart';
import 'ai_numbers_dialog.dart';

/// Dollars as people read them.
String aiDollars(double dollars) => dollars > 0 && dollars < 0.01
    ? 'less than \$0.01'
    : '\$${dollars.toStringAsFixed(2)}';

String _tokens(int n) {
  final digits = n.toString();
  final out = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) out.write(',');
    out.write(digits[i]);
  }
  return out.toString();
}

/// This month's requests, tokens and cost, per provider and model.
final class AiUsageSummary extends StatelessWidget {
  const AiUsageSummary({super.key, required this.ai});

  final AiAssistant ai;

  @override
  Widget build(BuildContext context) {
    final spend = ai.ledger.spend(ai.prices);
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return Padding(
      key: const ValueKey('ai-usage'),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(AppIcons.usage),
              const SizedBox(width: 16),
              Expanded(
                child: Text(
                  spend.calls == 0
                      ? 'Nothing used this month.'
                      : 'This month: ${aiDollars(spend.cost)} for '
                            '${spend.calls} '
                            'request${spend.calls == 1 ? '' : 's'}.',
                  style: theme.textTheme.bodyLarge,
                ),
              ),
            ],
          ),
          for (final e in spend.entries)
            Padding(
              padding: const EdgeInsets.only(left: 40, top: 6),
              child: Text(
                '${e.provider.company ?? 'Your endpoint'}, ${e.model}: '
                '${e.calls} request${e.calls == 1 ? '' : 's'}, '
                '${_tokens(e.usage.inputTokens)} tokens sent, '
                '${_tokens(e.usage.outputTokens)} received'
                '${switch (ai.prices.price(e.provider, e.model)) {
                  final p? => ', ${aiDollars(p.cost(e.usage))}',
                  null => ', price unknown',
                }}',
                style: muted,
              ),
            ),
          if (spend.unpricedCalls > 0)
            Padding(
              padding: const EdgeInsets.only(left: 40, top: 6),
              child: Text(
                'Models without a price aren\'t in the cost or the limit: '
                'add their price under Prices.',
                style: muted,
              ),
            ),
          Padding(
            padding: const EdgeInsets.only(left: 40, top: 6),
            child: Text(
              'Counted on this device from what each provider reports. '
              'Your provider\'s bill is what counts.',
              style: muted,
            ),
          ),
        ],
      ),
    );
  }
}

/// The monthly limit: once this month's cost reaches it, nothing more is
/// sent until next month.
final class AiMonthlyLimitTile extends StatelessWidget {
  const AiMonthlyLimitTile({super.key, required this.ai});

  final AiAssistant ai;

  /// The highest limit that can be typed.
  static const maxDollars = 100000.0;

  Future<void> _edit(BuildContext context) async {
    final result = await showDialog<AiNumbers>(
      context: context,
      builder: (_) => AiNumbersDialog(
        title: 'Monthly limit',
        text:
            'When this month\'s cost reaches it, $appName sends nothing more '
            'until next month. Leave it empty for no limit.',
        fields: [('US dollars a month', ai.ledger.monthlyCap)],
        max: AiMonthlyLimitTile.maxDollars,
        allowEmpty: true,
      ),
    );
    if (result case (reset: false, values: [final dollars])) {
      ai.setMonthlyCap(dollars);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cap = ai.ledger.monthlyCap;
    final reached = ai.ledger.capReached(ai.prices);
    return ListTile(
      key: const ValueKey('ai-cap'),
      leading: const Icon(AppIcons.bill),
      title: const Text('Monthly limit'),
      subtitle: Text(switch (cap) {
        null => 'No limit',
        final c when reached =>
          '${aiDollars(c)} a month: reached, nothing more is sent until '
              'next month',
        final c => '${aiDollars(c)} a month',
      }),
      trailing: const Icon(AppIcons.chevron),
      onTap: () => _edit(context),
    );
  }
}
