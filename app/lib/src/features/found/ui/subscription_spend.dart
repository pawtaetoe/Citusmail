// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';
import 'package:mail_sort/mail_sort.dart';

import '../../../core/theme/citusmail_theme.dart';
import '../../../core/widgets/stacking_row.dart';
import '../../../core/widgets/ui/ui.dart';
import '../state/prices.dart';
import '../state/subscriptions_model.dart';

/// The overview: what the active subscriptions cost a year, a month and
/// a day, and how the year splits between them (one bar per currency;
/// prices are never converted).
final class SubscriptionsOverview extends StatelessWidget {
  const SubscriptionsOverview({
    super.key,
    required this.model,
    required this.soon,
    required this.onSelect,
    required this.today,
  });

  final SubscriptionsModel model;
  final int soon;
  final void Function(Subscription) onSelect;
  final DateTime today;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final active = model.active;
    final unpriced = active.where((s) => s.yearly == null).length;
    // Per currency, the biggest spend first.
    final byCurrency = <String, List<Subscription>>{};
    for (final s in active) {
      if (s.yearly case final y?) {
        byCurrency.putIfAbsent(y.currency, () => []).add(s);
      }
    }
    int total(List<Subscription> list) =>
        list.fold(0, (sum, s) => sum + s.yearly!.minor);
    final currencies = byCurrency.keys.toList()
      ..sort((a, b) => total(byCurrency[b]!).compareTo(total(byCurrency[a]!)));

    return CitusCard(
      margin: const EdgeInsets.symmetric(vertical: 8),
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Your subscriptions', style: theme.textTheme.titleLarge),
          const SizedBox(height: 4),
          Text(
            [
              '${active.length} active',
              if (soon > 0) '$soon renewing within a week',
              if (unpriced > 0) '$unpriced without a known price',
            ].join(' · '),
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
          for (final (i, currency) in currencies.indexed) ...[
            if (i > 0)
              const Divider(height: 32)
            else
              const SizedBox(height: 18),
            SubscriptionSpend(
              yearly: Money(total(byCurrency[currency]!), currency),
              subscriptions: byCurrency[currency]!,
              onSelect: onSelect,
              today: today,
            ),
          ],
          if (currencies.length > 1) ...[
            const SizedBox(height: 12),
            Text(
              'Prices in different currencies are added up separately.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// One currency's spend: per year, month and day, and the split.
final class SubscriptionSpend extends StatelessWidget {
  const SubscriptionSpend({
    super.key,
    required this.yearly,
    required this.subscriptions,
    required this.onSelect,
    required this.today,
  });

  final Money yearly;
  final List<Subscription> subscriptions;
  final void Function(Subscription) onSelect;
  final DateTime today;

  /// Charges within the coming week are time-sensitive: citrus.
  bool _thisWeek(Subscription s) {
    final days = s.daysToNextCharge(today);
    return days != null && days >= 0 && days < 7;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final palette = CitusPalette.chart(theme.brightness);
    final c = yearly.currency;
    final sorted = [...subscriptions]
      ..sort((a, b) => b.yearly!.minor.compareTo(a.yearly!.minor));
    final shown = sorted.length > palette.length
        ? sorted.take(palette.length - 1).toList()
        : sorted;
    final others = sorted.skip(shown.length).toList();
    final parts = <({String name, int minor, Color color, Subscription? s})>[
      for (final (i, s) in shown.indexed)
        (
          name: s.name,
          minor: s.yearly!.minor,
          color: _thisWeek(s) ? CitusPalette.citrus : palette[i],
          s: s,
        ),
      if (others.isNotEmpty)
        (
          name: '${others.length} others',
          minor: others.fold(0, (sum, s) => sum + s.yearly!.minor),
          color: colors.outline,
          s: null,
        ),
    ];
    String pct(int minor) {
      final p = minor * 100 / yearly.minor;
      return p < 1 ? '<1%' : '${p.round()}%';
    }

    final year = SpendFigure(
      label: 'Per year',
      value: Prices.format(yearly),
      big: true,
    );
    final month = SpendFigure(
      label: 'Per month',
      value: Prices.format(Money((yearly.minor / 12).round(), c)),
    );
    final day = SpendFigure(
      label: 'Per day',
      value: Prices.format(Money((yearly.minor / 365).round(), c)),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final narrow = StackingRow.isNarrow(context, constraints.maxWidth);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (narrow)
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: CitusSpace.m,
                children: [year, month, day],
              )
            else
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: CitusSpace.m,
                children: [
                  Expanded(flex: 4, child: year),
                  Expanded(flex: 3, child: month),
                  Expanded(flex: 3, child: day),
                ],
              ),
            const SizedBox(height: 16),
            // The split: one bar, a 2px gap between parts.
            ClipRRect(
              borderRadius: BorderRadius.circular(CitusTokens.radiusMark),
              child: SizedBox(
                height: 14,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final (i, part) in parts.indexed) ...[
                      if (i > 0) const SizedBox(width: 2),
                      Expanded(
                        flex: part.minor < 1 ? 1 : part.minor,
                        child: Tooltip(
                          message:
                              '${part.name}: ${Prices.format(Money(part.minor, c))} '
                              'a year (${pct(part.minor)})',
                          child: ColoredBox(color: part.color),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            for (final part in parts)
              InkWell(
                borderRadius: BorderRadius.circular(CitusTokens.radiusControl),
                onTap: part.s == null ? null : () => onSelect(part.s!),
                child: CitusEdgeRing(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: 6,
                      horizontal: 2,
                    ),
                    child: _SpendRow(
                      color: part.color,
                      name: part.name,
                      thisWeek: part.s != null && _thisWeek(part.s!),
                      amount: '${Prices.format(Money(part.minor, c))} a year',
                      share: pct(part.minor),
                      stacked: narrow,
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// One part of the split: its colour and name, then what it costs. Where
/// the card is narrow for its text, the cost goes under the name.
final class _SpendRow extends StatelessWidget {
  const _SpendRow({
    required this.color,
    required this.name,
    required this.thisWeek,
    required this.amount,
    required this.share,
    required this.stacked,
  });

  final Color color;
  final String name;
  final bool thisWeek;
  final String amount;
  final String share;
  final bool stacked;

  static const _dot = 10.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    const figures = [FontFeature.tabularFigures()];
    final dot = Container(
      width: _dot,
      height: _dot,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(CitusTokens.radiusMark),
      ),
    );
    const badge = CitusBadge('this week', tone: BadgeTone.accent);
    final cost = Text(
      amount,
      style: theme.textTheme.bodyMedium?.copyWith(fontFeatures: figures),
    );
    final percent = Text(
      share,
      textAlign: TextAlign.end,
      style: theme.textTheme.bodySmall?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
        fontFeatures: figures,
      ),
    );
    if (stacked) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            spacing: _dot,
            children: [
              dot,
              Expanded(child: Text(name, style: theme.textTheme.bodyMedium)),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(left: _dot * 2),
            child: Wrap(
              spacing: CitusSpace.s,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [cost, percent, if (thisWeek) badge],
            ),
          ),
        ],
      );
    }
    return Row(
      children: [
        dot,
        const SizedBox(width: _dot),
        Expanded(
          child: Text(
            name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyMedium,
          ),
        ),
        if (thisWeek)
          const Padding(padding: EdgeInsets.only(right: 8), child: badge),
        cost,
        // A column that lines the shares up, as wide as "100%" needs.
        SizedBox(
          width: MediaQuery.textScalerOf(context).scale(44),
          child: percent,
        ),
      ],
    );
  }
}

/// A labelled number: "Per month / S$29.96".
final class SpendFigure extends StatelessWidget {
  const SpendFigure({
    super.key,
    required this.label,
    required this.value,
    this.big = false,
  });

  final String label;
  final String value;
  final bool big;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: theme.textTheme.labelMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        // Shrinks rather than wraps when a price is long.
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            value,
            maxLines: 1,
            style:
                (big
                        ? theme.textTheme.headlineSmall
                        : theme.textTheme.titleLarge)
                    ?.copyWith(
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
          ),
        ),
      ],
    );
  }
}
