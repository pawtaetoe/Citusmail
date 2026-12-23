// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:flutter/material.dart';
import 'package:mail_extract/mail_extract.dart';
import 'package:mail_sort/mail_sort.dart';
import 'package:mail_view/mail_view.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/ui/ui.dart';
import '../../../services/reminders.dart';
import '../../found/state/prices.dart';
import '../../found/ui/appointment_text.dart';
import '../../found/ui/booking_text.dart';
import '../../found/ui/event_text.dart';
import '../../reader/ui/add_to_calendar.dart';
import '../../reader/ui/calendar_files.dart';
import '../state/calendar_model.dart';

/// "Today", "Tomorrow", else "Tue 12 Nov" (with the year when not
/// [now]'s).
String dayLabel(DateTime day, {required DateTime now}) {
  final today = DateTime.utc(now.year, now.month, now.day);
  return switch (DateTime.utc(
    day.year,
    day.month,
    day.day,
  ).difference(today).inDays) {
    0 => 'Today',
    1 => 'Tomorrow',
    -1 => 'Yesterday',
    _ => BookingText.day(day, now: now),
  };
}

/// The icon for [item]'s kind.
IconData iconOf(CalendarItem item) => switch (item.item) {
  final Booking b => BookingText.icon(b.kind),
  final Appointment a => AppointmentWords.icon(a.kind),
  final Event e => EventWords.icon(e.kind),
  Reminder(kind: ReminderKind.billDue) => AppIcons.bill,
  Reminder(kind: ReminderKind.trialEnds) => AppIcons.trial,
  Reminder() => AppIcons.subscriptions,
  _ => AppIcons.event,
};

/// What [item] is called.
String titleOf(CalendarItem item) => switch (item.item) {
  final Booking b when item.checkOut => 'Check out: ${BookingText.title(b)}',
  final Booking b => BookingText.title(b),
  final Appointment a => a.title,
  final Event e => e.title,
  final Reminder r => r.name,
  _ => '',
};

/// One day's heading and what is on it.
final class DaySection extends StatelessWidget {
  const DaySection({
    super.key,
    required this.day,
    required this.items,
    required this.now,
    required this.onOpen,
    this.over = false,
  });

  final DateTime day;
  final List<CalendarItem> items;
  final DateTime now;
  final bool over;
  final void Function(CalendarItem item) onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 18, 4, 6),
          child: Semantics(
            header: true,
            child: Text(
              dayLabel(day, now: now),
              style: theme.textTheme.titleSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
        for (final i in items)
          ItemTile(item: i, over: over, now: now, onOpen: () => onOpen(i)),
      ],
    );
  }
}

/// One item: an icon for its kind, the time, what it is, and where.
final class ItemTile extends StatelessWidget {
  const ItemTile({
    super.key,
    required this.item,
    required this.now,
    required this.onOpen,
    this.over = false,
  });

  final CalendarItem item;
  final DateTime now;
  final VoidCallback onOpen;
  final bool over;

  IconData get _icon => iconOf(item);

  String get _title => titleOf(item);

  /// "3:30 PM", "3:30 – 4:15 PM", "All day".
  String _time(BuildContext context) {
    final start = item.start;
    if (!start.hasTime) return 'All day';
    final String Function(PlaceTime) time = switch (item.source) {
      CalendarSource.trip => (t) => BookingText.time(context, t),
      _ => (t) => AppointmentWords.time(context, t),
    };
    final end = item.end;
    // A stay's check-in shows alone; its check-out has its own row.
    if (end == null ||
        !end.hasTime ||
        end.day != start.day ||
        end.compareTo(start) <= 0) {
      return time(start);
    }
    return '${time(start)} – ${time(end)}';
  }

  String _detail(BuildContext context) => switch (item.item) {
    final Booking b => BookingText.detail(context, b),
    final Appointment a => AppointmentWords.detail(a),
    final Event e => EventWords.detail(e),
    final Reminder r => switch (r.kind) {
      ReminderKind.billDue => [
        'Bill due',
        if (r.amount case final a?) Prices.format(a),
      ].join(' · '),
      ReminderKind.trialEnds => [
        'Free trial ends',
        if (r.amount case final a?) 'then ${ReminderWords.price(a, r.cadence)}',
      ].join(' · '),
      _ => [
        'Renews',
        if (r.amount case final a?) ReminderWords.price(a, r.cadence),
      ].join(' · '),
    },
    _ => '',
  };

  CalendarInvite? _invite() {
    final stamp = now.toUtc();
    return switch (item.item) {
      final Booking b => BookingCalendar.invite(b, now: stamp),
      final Appointment a => AppointmentCalendar.invite(a, now: stamp),
      final Event e => EventCalendar.invite(e, now: stamp),
      _ => null,
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final cancelled = item.cancelled;
    final detail = _detail(context);
    final title = _title;
    return CitusCard(
      margin: const EdgeInsets.symmetric(vertical: 3),
      padding: EdgeInsets.zero,
      child: ListTile(
        key: ValueKey('calendar-${item.key}'),
        contentPadding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
        onTap: onOpen,
        leading: Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: over || cancelled
                ? colors.surfaceContainerHighest
                : colors.primaryContainer,
            borderRadius: BorderRadius.circular(CitusTokens.radiusControl),
          ),
          child: Icon(
            _icon,
            color: over || cancelled
                ? colors.onSurfaceVariant
                : colors.onPrimaryContainer,
          ),
        ),
        title: Text(
          title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.titleSmall?.copyWith(
            decoration: cancelled ? TextDecoration.lineThrough : null,
            color: over ? colors.onSurfaceVariant : null,
          ),
        ),
        subtitle: Text(
          [_time(context), if (detail.isNotEmpty) detail].join(' · '),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: cancelled
            // Clear of the edge, where the button's own padding would be.
            ? const Padding(
                padding: EdgeInsets.only(right: 8),
                child: CitusBadge('Cancelled', tone: BadgeTone.danger),
              )
            : CalendarFiles.canOpen && !over && item.item is! Reminder
            ? CitusButton.icon(
                tooltip: 'Add to calendar',
                icon: AppIcons.addToCalendar,
                onPressed: () => addToCalendar(context, _invite()),
              )
            : null,
      ),
    );
  }
}
