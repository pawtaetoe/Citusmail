// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../app/app.dart' show appName;
import '../../../core/state/load_state.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/empty_state.dart';
import '../../../core/widgets/load_failed_view.dart';
import '../../../core/widgets/page_scaffold.dart';
import '../../../core/widgets/skeleton_rows.dart';
import '../../../core/widgets/ui/ui.dart';
import '../../inbox/state/mail_controller.dart';
import '../../reader/ui/email_page.dart';
import '../state/calendar_dates.dart';
import '../state/calendar_model.dart';
import 'day_list.dart';
import 'month_grid.dart';

/// The calendar on a page of its own (wide screens, "All features").
final class CalendarPage extends StatelessWidget {
  const CalendarPage({super.key, required this.controller, this.now});

  final MailController controller;

  /// Now (tests).
  final DateTime Function()? now;

  @override
  Widget build(BuildContext context) => PageScaffold(
    title: 'Calendar',
    // The title lines up with the panes when they are side by side.
    maxWidth: MediaQuery.sizeOf(context).width >= CalendarView.twoPaneWidth
        ? CalendarView.maxWidth
        : PageScaffold.width,
    help: (
      tooltip: 'What is on the calendar?',
      onPressed: () => CalendarView.explain(context),
    ),
    body: SafeArea(
      top: false,
      child: CalendarView(controller: controller, now: now),
    ),
  );
}

/// Everything dated found in your mail, by day: trips (each flight,
/// train, stay), appointments, and events, meetings and interviews. What
/// is coming up first, the past on request, and a month above with a dot
/// on each busy day (tap one to see only it). Each item opens the email
/// it came from, and goes to the user's own calendar app on request.
final class CalendarView extends StatefulWidget {
  const CalendarView({super.key, required this.controller, this.now});

  final MailController controller;

  /// Now (tests).
  final DateTime Function()? now;

  /// From this wide, the month and the agenda side by side.
  static const twoPaneWidth = 840.0;

  /// From this wide, what is on each day shows in the month too.
  static const chipsWidth = 1200.0;

  /// The widest the two panes get together, centred beyond.
  static const maxWidth = 1400.0;

  /// What the calendar shows, and where it comes from.
  static Future<void> explain(BuildContext context) => showDialog<void>(
    context: context,
    builder: (context) => CitusDialog(
      title: const Text('What is on the calendar?'),
      description:
          'Everything with a date that $appName found in your mail, on this '
          'device: flights, trains and hotel stays from Trips, appointments, '
          'and tickets, tours, meetings and interviews from Events.\n\n'
          'Times are yours when the email gives an exact time; a flight or a '
          'hotel shows the time at the place. Something marked "Not a …" on '
          'its page is left out here too.\n\n'
          'Tap an item to read its email. "Add to calendar" hands it to your '
          'own calendar app; nothing is sent anywhere.',
      actions: [
        CitusButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('OK'),
        ),
      ],
    ),
  );

  @override
  State<CalendarView> createState() => _CalendarViewState();
}

final class _CalendarViewState extends State<CalendarView> {
  /// The app's calendar, kept between visits (a fixed [CalendarView.now],
  /// in tests, gets one of its own).
  late final CalendarModel _model = widget.now == null
      ? CalendarModel.of(widget.controller.services)
      : CalendarModel(widget.controller.services, now: widget.now);
  bool _showPast = false;

  /// The month shown above the list (its first day).
  late DateTime _month = DateTime(_model.today.year, _model.today.month);

  /// The day picked in the month: only it is listed.
  DateTime? _picked;

  /// The week shown when folded to one row (its Monday).
  late DateTime _week = mondayOf(_model.today);

  /// The whole month, or one week. Null until the user chooses: a week on
  /// a phone (the list gets the room), the month on wider screens.
  bool? _monthOpen;

  @override
  void initState() {
    super.initState();
    // What was found before shows at once; news is looked for meanwhile,
    // and again when new mail changes the counts while this is open.
    _model.refresh();
    widget.controller.counts.addListener(_model.refresh);
  }

  @override
  void dispose() {
    widget.controller.counts.removeListener(_model.refresh);
    if (widget.now != null) _model.dispose();
    super.dispose();
  }

  Future<void> _open(CalendarItem item) async {
    final message = widget.controller.messageById(item.messageId);
    if (message == null) return;
    await EmailPage.open(context, widget.controller, message, title: 'Email');
  }

  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).colorScheme.surface,
    child: ListenableBuilder(
      listenable: _model,
      builder: (context, _) => switch (_model.state) {
        Loading() => const SkeletonRows(
          label: 'Putting the calendar together…',
          maxWidth: PageScaffold.width,
        ),
        LoadFailed(:final reason) => LoadFailedView(
          reason: reason,
          onRetry: _model.load,
        ),
        Loaded() => Stack(
          children: [
            LayoutBuilder(
              builder: (context, constraints) =>
                  _model.items.isNotEmpty &&
                      constraints.maxWidth >= CalendarView.twoPaneWidth
                  ? _sideBySide(context, constraints.maxWidth)
                  : _list(context),
            ),
            // A thin line while looking for news; what was found stays.
            if (_model.busy)
              const Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: LinearProgressIndicator(
                  key: ValueKey('calendar-refreshing'),
                  minHeight: 2,
                ),
              ),
          ],
        ),
      },
    ),
  );

  /// The month, or one week when [open] is false. [roomy]: side by side,
  /// with taller days and no folding; [chips] also puts what is on each
  /// day in its cell.
  Widget _grid({required bool open, double? roomy, bool chips = false}) {
    final picked = _picked;
    final weekEnd = _week.add(const Duration(days: 6));
    return MonthGrid(
      month: _month,
      week: open ? null : _week,
      today: _model.today,
      busy: open
          ? _model.busyDays(_month)
          : {
              ..._model.busyDays(DateTime(_week.year, _week.month)),
              ..._model.busyDays(DateTime(weekEnd.year, weekEnd.month)),
            },
      picked: picked,
      cellHeight: roomy ?? MonthGrid.phoneCellHeight,
      itemsOn: chips ? _model.on : null,
      now: _model.now(),
      onOpen: _open,
      onMonth: (m) => setState(() => _month = m),
      onWeek: (w) => setState(() => _week = w),
      // Side by side, the month always shows.
      onFold: roomy != null
          ? null
          : () => setState(() {
              _monthOpen = !open;
              // Fold to the week of what is in view, and back.
              if (open) {
                _week = mondayOf(
                  picked ??
                      (_month.year == _model.today.year &&
                              _month.month == _model.today.month
                          ? _model.today
                          : _month),
                );
              } else {
                _month = monthOfWeek(_week, today: _model.today);
              }
            }),
      onPick: (d) => setState(() => _picked = d == picked ? null : d),
    );
  }

  /// What is on: the day picked, else what is coming up (and the past on
  /// request), by day.
  List<Widget> _agenda() {
    final now = _model.now();
    final upcoming = _model.upcoming;
    final past = _model.past;
    final picked = _picked;
    Widget day(CalendarDay d, {bool over = false}) => DaySection(
      key: ValueKey('calendar-day-${d.day.toIso8601String()}'),
      day: d.day,
      items: d.items,
      now: now,
      over: over,
      onOpen: _open,
    );
    return [
      if (picked != null) ...[
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Align(
            alignment: Alignment.centerLeft,
            child: CitusChip(
              label: Text(dayLabel(picked, now: now)),
              onDeleted: () => setState(() => _picked = null),
              deleteTooltip: 'Show every day',
            ),
          ),
        ),
        if (_model.on(picked) case final items when items.isNotEmpty)
          day((day: picked, items: items), over: picked.isBefore(_model.today))
        else
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Center(child: Text('Nothing on this day')),
          ),
      ] else ...[
        if (upcoming.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Center(child: Text('Nothing coming up')),
          ),
        for (final d in upcoming) day(d),
        if (past.isNotEmpty) ...[
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: CitusButton(
              key: const ValueKey('calendar-past'),
              variant: CitusButtonVariant.link,
              onPressed: () => setState(() => _showPast = !_showPast),
              child: Text(_showPast ? 'Hide past' : 'Show past'),
            ),
          ),
          if (_showPast)
            for (final d in past) day(d, over: true),
        ],
      ],
    ];
  }

  /// Phones (and anything narrow): the week or the month, then what is
  /// on, in one column.
  Widget _list(BuildContext context) => Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: PageScaffold.width),
      child: ListView(
        key: const ValueKey('calendar-list'),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          if (_model.items.isEmpty)
            const EmptyState(
              icon: AppIcons.calendar,
              text: 'Nothing on the calendar',
              hint:
                  'Trips, appointments, tickets and meetings show here, by day, '
                  'once their emails are in your mail.',
            )
          else ...[
            LayoutBuilder(
              builder: (context, constraints) =>
                  _grid(open: _monthOpen ?? constraints.maxWidth >= 560),
            ),
            ..._agenda(),
          ],
        ],
      ),
    ),
  );

  /// Wider windows: the month on the left, staying put, with roomier
  /// days (and what is on each, from [CalendarView.chipsWidth]); what is
  /// on, scrolling on its own, on the right. As wide as the window
  /// allows, to [CalendarView.maxWidth], like the inbox's panes.
  Widget _sideBySide(BuildContext context, double width) {
    final scaler = MediaQuery.textScalerOf(context);
    final chips = width >= CalendarView.chipsWidth;
    final content = math.min(width, CalendarView.maxWidth) - 2 * 16;
    // The agenda gets a reading column; the month takes the rest.
    final agenda = chips
        ? (content * 0.36).clamp(360.0, 480.0)
        : (content * 0.5).clamp(320.0, 560.0);
    final cellHeight = chips
        ? DayCell.chipsHeight(scaler)
        : math.max(52.0, scaler.scale(52));
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: CalendarView.maxWidth),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            key: const ValueKey('calendar-panes'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: SingleChildScrollView(
                  key: const ValueKey('calendar-month-pane'),
                  padding: const EdgeInsets.only(bottom: 24),
                  child: _grid(open: true, roomy: cellHeight, chips: chips),
                ),
              ),
              const SizedBox(width: 24),
              SizedBox(
                width: agenda,
                child: ListView(
                  key: const ValueKey('calendar-list'),
                  padding: const EdgeInsets.only(bottom: 32),
                  children: _agenda(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
