// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/theme/citusmail_theme.dart';
import '../../../core/widgets/stacking_row.dart';
import '../../../core/widgets/ui/ui.dart';
import '../state/calendar_dates.dart';
import '../state/calendar_model.dart';
import 'day_list.dart';

/// A month, Monday first, with a dot under each day that has something
/// on; arrows go to the month before and after. With [itemsOn] (wide
/// windows), each day lists what is on it instead of the dot.
///
/// Arrow keys go from day to day, past what is on them; Tab goes through
/// that too.
final class MonthGrid extends StatefulWidget {
  const MonthGrid({
    super.key,
    required this.month,
    required this.week,
    required this.today,
    required this.busy,
    required this.picked,
    required this.onMonth,
    required this.onWeek,
    required this.onFold,
    required this.onPick,
    required this.now,
    required this.onOpen,
    this.cellHeight = phoneCellHeight,
    this.itemsOn,
  });

  /// A day's height on a phone: a full 48dp touch target, as the seven
  /// columns are narrow.
  static const phoneCellHeight = 48.0;

  final DateTime month;

  /// When folded to one row: that week's Monday.
  final DateTime? week;
  final ValueChanged<DateTime> onWeek;

  /// Folds to one week and back; null when the month always shows.
  final VoidCallback? onFold;
  final DateTime today;
  final Set<DateTime> busy;
  final DateTime? picked;
  final ValueChanged<DateTime> onMonth;
  final ValueChanged<DateTime> onPick;
  final double cellHeight;

  /// What is on a day, to list in its cell.
  final List<CalendarItem> Function(DateTime day)? itemsOn;
  final DateTime now;
  final void Function(CalendarItem item) onOpen;

  @override
  State<MonthGrid> createState() => _MonthGridState();
}

final class _MonthGridState extends State<MonthGrid> {
  static const _weekdays = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];

  /// The weekday letters' row (not something to tap).
  static const _weekdayHeight = 40.0;

  /// One for each day of the longest month, in the order days are shown.
  final _days = [
    for (var i = 0; i < 31; i++) FocusNode(debugLabel: 'calendar day $i'),
  ];

  @override
  void dispose() {
    for (final node in _days) {
      node.dispose();
    }
    super.dispose();
  }

  /// Moves the focus from the day at [index] of [count], the first of
  /// them after [lead] empty cells. In a row above or below without that
  /// weekday, the first or last day; past the grid's edge, to what is
  /// there.
  void _move(
    DirectionalFocusIntent intent,
    int index, {
    required int count,
    required int lead,
  }) {
    const perRow = DateTime.daysPerWeek;
    int rowOf(int index) => (lead + index) ~/ perRow;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final step = switch (intent.direction) {
      TraversalDirection.up => -perRow,
      TraversalDirection.down => perRow,
      TraversalDirection.left => rtl ? 1 : -1,
      TraversalDirection.right => rtl ? -1 : 1,
    };
    final target = index + step;
    final leaves = switch (intent.direction) {
      TraversalDirection.up => rowOf(index) == 0,
      TraversalDirection.down => rowOf(index) == rowOf(count - 1),
      TraversalDirection.left || TraversalDirection.right =>
        target < 0 || target >= count || rowOf(target) != rowOf(index),
    };
    if (leaves) {
      DirectionalFocusAction().invoke(intent);
      return;
    }
    FocusTraversalPolicy.defaultTraversalRequestFocusCallback(
      _days[target.clamp(0, count - 1)],
      alignmentPolicy: step < 0
          ? ScrollPositionAlignmentPolicy.keepVisibleAtStart
          : ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
    );
  }

  @override
  Widget build(BuildContext context) {
    final MonthGrid(
      :month,
      :week,
      :today,
      :busy,
      :picked,
      :onMonth,
      :onWeek,
      onFold: fold,
      :onPick,
      :now,
      :onOpen,
      :cellHeight,
      :itemsOn,
    ) = widget;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final material = MaterialLocalizations.of(context);
    final first = week ?? DateTime(month.year, month.month);
    final count = week != null
        ? DateTime.daysPerWeek
        : DateUtils.getDaysInMonth(month.year, month.month);
    final lead = first.weekday - 1;
    Widget cell(int index) {
      final day = DateTime(first.year, first.month, first.day + index);
      return Actions(
        actions: {
          DirectionalFocusIntent: CallbackAction<DirectionalFocusIntent>(
            onInvoke: (intent) {
              _move(intent, index, count: count, lead: lead);
              return null;
            },
          ),
        },
        child: DayCell(
          day: day,
          today: today,
          busy: busy.contains(day),
          picked: picked == day,
          focusNode: _days[index],
          onTap: onPick,
          items: itemsOn?.call(day),
          now: now,
          onOpen: onOpen,
        ),
      );
    }

    final cells = <Widget>[
      for (var i = 0; i < lead; i++) const SizedBox.shrink(),
      for (var i = 0; i < count; i++) cell(i),
    ];
    return CitusCard(
      margin: const EdgeInsets.symmetric(vertical: 8),
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 10),
      child: Column(
        children: [
          StackingRow(
            gap: 0,
            trailingGap: 0,
            leading: CitusButton.icon(
              tooltip: week == null ? 'Previous month' : 'Previous week',
              icon: AppIcons.chevronLeft,
              onPressed: () => week == null
                  ? onMonth(DateTime(month.year, month.month - 1))
                  : onWeek(DateTime(week.year, week.month, week.day - 7)),
            ),
            body: Text(
              material.formatMonthYear(
                week == null ? month : monthOfWeek(week, today: today),
              ),
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium,
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                CitusButton.icon(
                  tooltip: week == null ? 'Next month' : 'Next week',
                  icon: AppIcons.chevron,
                  onPressed: () => week == null
                      ? onMonth(DateTime(month.year, month.month + 1))
                      : onWeek(DateTime(week.year, week.month, week.day + 7)),
                ),
                if (fold != null)
                  IconButton(
                    key: const ValueKey('calendar-fold'),
                    tooltip: week == null ? 'Show one week' : 'Show the month',
                    icon: AnimatedRotation(
                      turns: week == null ? 0.5 : 0,
                      duration: CitusMotion.of(context, CitusMotion.fold),
                      child: const Icon(AppIcons.expand),
                    ),
                    onPressed: fold,
                  ),
              ],
            ),
          ),
          LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth / 7;
              return Wrap(
                children: [
                  for (final w in _weekdays)
                    SizedBox(
                      width: width,
                      height: _weekdayHeight,
                      // Over the day numbers: centred, or at the
                      // start of each wide day.
                      child: Align(
                        alignment: itemsOn == null
                            ? Alignment.center
                            : AlignmentDirectional.centerStart,
                        child: Padding(
                          padding: EdgeInsetsDirectional.only(
                            start: itemsOn == null ? 0 : 10,
                          ),
                          child: ExcludeSemantics(
                            child: Text(
                              w,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  for (final c in cells)
                    SizedBox(width: width, height: cellHeight, child: c),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

final class DayCell extends StatelessWidget {
  const DayCell({
    super.key,
    required this.day,
    required this.today,
    required this.busy,
    required this.picked,
    required this.focusNode,
    required this.onTap,
    required this.now,
    required this.onOpen,
    this.items,
  });

  final DateTime day;
  final DateTime today;
  final bool busy;
  final bool picked;

  /// The day's own, not that of what is on it.
  final FocusNode focusNode;
  final ValueChanged<DateTime> onTap;

  /// What is on the day, listed in the cell (wide windows); null shows a
  /// dot when [busy].
  final List<CalendarItem>? items;
  final DateTime now;
  final void Function(CalendarItem item) onOpen;

  /// At most this many lines in a cell: items, or some and "+N more".
  static const lines = 3;

  static double _numberHeight(TextScaler scaler) => scaler.scale(20) + 4;
  static double _lineHeight(TextScaler scaler) => scaler.scale(16) + 6;

  /// A day's height with its items listed.
  static double chipsHeight(TextScaler scaler) =>
      _numberHeight(scaler) + lines * _lineHeight(scaler) + 10;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isToday = day == today;
    final material = MaterialLocalizations.of(context);
    final items = this.items;
    final number = Text(
      '${day.day}',
      style: theme.textTheme.bodyMedium?.copyWith(
        color: picked ? colors.onPrimary : null,
        fontWeight: isToday ? FontWeight.w600 : null,
      ),
    );
    final decoration = BoxDecoration(
      color: picked ? colors.primary : null,
      border: isToday && !picked ? Border.all(color: colors.primary) : null,
      borderRadius: BorderRadius.circular(CitusTokens.radiusControl),
    );
    final label =
        '${material.formatFullDate(day)}'
        // Today is marked only by a border: say it.
        '${isToday ? ', today' : ''}'
        '${switch (items?.length) {
          null => busy ? ', something on' : '',
          0 => '',
          1 => ', 1 thing on',
          final n => ', $n things on',
        }}';
    // On the picked day's fill the ring is in the number's colour.
    Widget ringed(Widget child) => picked
        ? CitusEdgeRing.inset(color: colors.onPrimary, child: child)
        : CitusEdgeRing(child: child);
    if (items == null) {
      return Semantics(
        button: true,
        selected: picked,
        label: label,
        excludeSemantics: true,
        child: InkWell(
          key: ValueKey('calendar-cell-${day.toIso8601String()}'),
          focusNode: focusNode,
          borderRadius: BorderRadius.circular(CitusTokens.radiusControl),
          onTap: () => onTap(day),
          child: ringed(
            Container(
              margin: const EdgeInsets.all(2),
              decoration: decoration,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Flexible(child: FittedBox(child: number)),
                  Container(
                    width: 5,
                    height: 5,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: busy
                          ? (picked ? colors.onPrimary : colors.primary)
                          : Colors.transparent,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    // Wide: the day's number at the top, then what is on it.
    final scaler = MediaQuery.textScalerOf(context);
    final more = items.length > lines ? items.length - (lines - 1) : 0;
    final shown = more > 0 ? items.take(lines - 1) : items;
    return Padding(
      padding: const EdgeInsets.all(2),
      child: Stack(
        fit: StackFit.expand,
        children: [
          // The whole cell picks the day; the items on it open their emails.
          Semantics(
            button: true,
            selected: picked,
            label: label,
            excludeSemantics: true,
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                key: ValueKey('calendar-cell-${day.toIso8601String()}'),
                focusNode: focusNode,
                borderRadius: BorderRadius.circular(CitusTokens.radiusControl),
                onTap: () => onTap(day),
                // A faint edge, so each day's items read as its own.
                child: ringed(
                  Ink(
                    decoration: picked || isToday
                        ? decoration
                        : BoxDecoration(
                            border: Border.all(
                              color: colors.outlineVariant.withValues(
                                alpha: 0.5,
                              ),
                            ),
                            borderRadius: BorderRadius.circular(
                              CitusTokens.radiusControl,
                            ),
                          ),
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 2, 4, 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                IgnorePointer(
                  child: SizedBox(
                    height: _numberHeight(scaler),
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: Padding(
                        padding: const EdgeInsetsDirectional.only(start: 4),
                        child: ExcludeSemantics(
                          child: FittedBox(child: number),
                        ),
                      ),
                    ),
                  ),
                ),
                for (final i in shown)
                  ItemChip(
                    item: i,
                    height: _lineHeight(scaler),
                    over: i.endsAt.isBefore(now),
                    onOpen: () => onOpen(i),
                  ),
                if (more > 0)
                  SizedBox(
                    height: _lineHeight(scaler),
                    child: InkWell(
                      key: ValueKey('calendar-more-${day.toIso8601String()}'),
                      borderRadius: BorderRadius.circular(
                        CitusTokens.radiusMark,
                      ),
                      onTap: () => onTap(day),
                      child: ringed(
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            child: Text(
                              '+$more more',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: picked
                                    ? colors.onPrimary
                                    : colors.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// One item in a day of the month (wide windows): its kind's icon on its
/// kind's colour, and its title, cut short. Opens its email.
final class ItemChip extends StatelessWidget {
  const ItemChip({
    super.key,
    required this.item,
    required this.height,
    required this.over,
    required this.onOpen,
  });

  final CalendarItem item;
  final double height;
  final bool over;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final cancelled = item.cancelled;
    // Each page of "Found in your mail" its own tone.
    final (background, foreground) = over || cancelled
        ? (colors.surfaceContainerHighest, colors.onSurfaceVariant)
        : switch (item.source) {
            CalendarSource.trip => (
              colors.primaryContainer,
              colors.onPrimaryContainer,
            ),
            CalendarSource.appointment => (
              colors.secondaryContainer,
              colors.onSecondaryContainer,
            ),
            CalendarSource.event => (
              colors.tertiaryContainer,
              colors.onTertiaryContainer,
            ),
            CalendarSource.money => (
              colors.surfaceContainerHighest,
              colors.onSurface,
            ),
          };
    final title = titleOf(item);
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: SizedBox(
        height: height - 2,
        child: Semantics(
          button: true,
          label: cancelled ? '$title, cancelled' : title,
          excludeSemantics: true,
          child: Tooltip(
            message: title,
            waitDuration: const Duration(milliseconds: 600),
            child: Material(
              color: background,
              borderRadius: BorderRadius.circular(CitusTokens.radiusMark),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                key: ValueKey('calendar-chip-${item.key}'),
                onTap: onOpen,
                child: CitusEdgeRing(
                  radius: CitusTokens.radiusMark,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Row(
                      children: [
                        Icon(iconOf(item), size: 12, color: foreground),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: foreground,
                              decoration: cancelled
                                  ? TextDecoration.lineThrough
                                  : null,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
