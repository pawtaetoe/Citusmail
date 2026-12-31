// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Rows of names, dates and amounts show whole in a 320 wide window at 200%
// text, and look as before at normal text.

import 'package:citusmail/src/core/theme/citusmail_theme.dart';
import 'package:citusmail/src/core/widgets/detail_scaffold.dart';
import 'package:citusmail/src/core/widgets/stacking_row.dart';
import 'package:citusmail/src/core/widgets/time_choice_tile.dart';
import 'package:citusmail/src/core/widgets/ui/ui.dart';
import 'package:citusmail/src/features/calendar/ui/calendar_view.dart';
import 'package:citusmail/src/features/calendar/ui/day_list.dart';
import 'package:citusmail/src/features/compose/state/send_later_times.dart';
import 'package:citusmail/src/features/compose/ui/send_later_sheet.dart';
import 'package:citusmail/src/features/found/ui/appointments_page.dart';
import 'package:citusmail/src/features/found/ui/deliveries_page.dart';
import 'package:citusmail/src/features/found/ui/events_page.dart';
import 'package:citusmail/src/features/found/ui/found_parts.dart';
import 'package:citusmail/src/features/found/ui/returns_section.dart';
import 'package:citusmail/src/features/found/ui/subscription_spend.dart';
import 'package:citusmail/src/features/found/ui/subscription_tiles.dart';
import 'package:citusmail/src/features/found/ui/trips_page.dart';
import 'package:citusmail/src/features/inbox/state/mail_controller.dart';
import 'package:citusmail/src/features/inbox/state/message_list_model.dart';
import 'package:citusmail/src/features/organise/state/follow_up_times.dart';
import 'package:citusmail/src/features/organise/ui/follow_up_sheet.dart';
import 'package:citusmail/src/features/organise/ui/follow_ups_list.dart';
import 'package:citusmail/src/features/organise/ui/snooze_sheet.dart';
import 'package:citusmail/src/features/reader/ui/reader_notices.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_sort/mail_sort.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_sync/mail_sync.dart';

import 'support/app_fonts.dart';
import 'support/appointment_mail.dart';
import 'support/delivery_mail.dart';
import 'support/event_mail.dart';
import 'support/return_mail.dart';
import 'support/settle.dart';
import 'support/test_app.dart';
import 'support/trip_mail.dart';

final _now = DateTime(2026, 11, 4, 9);

Subscription _subscription(String name, int minor, {DateTime? next}) =>
    Subscription(
      company: '${name.toLowerCase().replaceAll(' ', '')}.example',
      name: name,
      records: const [],
      cadence: Cadence.monthly,
      amount: Money(minor, 'SGD'),
      status: SubscriptionStatus.active,
      nextCharge: next,
    );

void main() {
  // Real letter widths.
  setUpAll(loadAppFonts);

  Future<void> show(
    WidgetTester tester,
    Widget home, {
    double width = 320,
    double scale = 2,
  }) async {
    // Tall, so every row is built.
    tester.view.physicalSize = Size(width, 6000);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      MaterialApp(theme: CitusmailTheme.light(), home: home),
    );
  }

  Widget list(List<Widget> rows) => Scaffold(
    body: ListView(padding: const EdgeInsets.all(16), children: rows),
  );

  // No overflow, no text cut or at its row's edge, and no word broken.
  void expectWhole(
    WidgetTester tester,
    Finder rows, {
    double edge = CitusSpace.s,
  }) {
    expect(tester.takeException(), isNull);
    expect(rows, findsWidgets);
    for (final row in rows.evaluate()) {
      final box = tester.getRect(find.byWidget(row.widget));
      final texts = find.descendant(
        of: find.byWidget(row.widget),
        matching: find.byType(RichText),
      );
      for (final element in texts.evaluate()) {
        final text = element.renderObject! as RenderParagraph;
        final words = text.text.toPlainText();
        expect(text.didExceedMaxLines, isFalse, reason: '"$words" is cut');
        expect(
          text.getMinIntrinsicWidth(double.infinity),
          lessThanOrEqualTo(text.size.width + 0.5),
          reason: '"$words" is broken in a word',
        );
        final right = text.localToGlobal(Offset(text.size.width, 0)).dx;
        expect(
          right,
          lessThanOrEqualTo(box.right - edge),
          reason: '"$words" is at the edge',
        );
      }
    }
  }

  group('found in mail', () {
    late TestApp app;
    setUp(() async {
      app = await TestApp.create();
      app.services.settings.autoRead = false;
    });
    tearDown(() => app.dispose());

    MailController controller() {
      final controller = MailController(app.services);
      addTearDown(controller.dispose);
      return controller;
    }

    FollowUp followUp(String id, {DateTime? returned}) => FollowUp(
      messageId: id,
      accountId: app.store.accounts.all().first.id,
      due: _now.add(const Duration(days: 3)).toUtc(),
      sentAt: _now.subtract(const Duration(days: 4)).toUtc(),
      subject: 'Quote for the new office chairs',
      recipients: [
        MailAddress(
          displayName: 'Priya Raman',
          localPart: 'priya',
          domain: 'studio.example',
        ),
      ],
      returnedAt: returned,
    );

    testWidgets('events', (tester) async {
      seedEvents(app.store, now: _now.toUtc());
      await show(
        tester,
        EventsPage(controller: controller(), now: () => _now.toUtc()),
      );
      await settleMail(tester);
      expectWhole(tester, find.byType(EventTile));
    });

    testWidgets('appointments', (tester) async {
      seedAppointments(app.store, now: _now.toUtc());
      await show(
        tester,
        AppointmentsPage(controller: controller(), now: () => _now.toUtc()),
      );
      await settleMail(tester);
      expectWhole(tester, find.byType(AppointmentTile));
    });

    testWidgets('trips', (tester) async {
      seedTrips(app.store, now: _now.toUtc());
      await show(
        tester,
        TripsPage(controller: controller(), now: () => _now.toUtc()),
      );
      await settleMail(tester);
      expect(find.text('Cancelled'), findsWidgets);
      expectWhole(tester, find.byType(TripCard));
    });

    testWidgets('the calendar', (tester) async {
      seedEvents(app.store, now: _now.toUtc());
      seedTrips(app.store, now: _now.toUtc());
      await show(
        tester,
        CalendarPage(controller: controller(), now: () => _now),
      );
      // It loads four pages' items.
      for (var i = 0; i < 4; i++) {
        await settleMail(tester);
      }
      await tester.tap(find.byKey(const ValueKey('calendar-past')));
      await tester.pumpAndSettle();
      expect(find.text('Cancelled'), findsWidgets);
      expectWhole(tester, find.byType(ItemTile));
      expectWhole(
        tester,
        find.ancestor(
          of: find.text('November 2026'),
          matching: find.byType(StackingRow),
        ),
        edge: 0,
      );
    });

    testWidgets('deliveries and returns', (tester) async {
      seedDeliveries(app.store, now: _now.toUtc());
      seedReturns(app.store, now: _now.toUtc());
      await show(
        tester,
        DeliveriesPage(controller: controller(), now: () => _now.toUtc()),
      );
      await settleMail(tester);
      expectWhole(tester, find.byType(DeliveryTile));
      expectWhole(tester, find.byType(ReturnTile));

      await tester.tap(find.text('Returned').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Show 1 returned or kept'));
      await tester.pumpAndSettle();
      expectWhole(
        tester,
        find.ancestor(
          of: find.text('List again'),
          matching: find.byType(StackingTile),
        ),
      );
    });

    testWidgets('follow-ups', (tester) async {
      FollowUpTimes.clock = () => _now;
      addTearDown(() => FollowUpTimes.clock = DateTime.now);
      final mail = controller();
      await show(
        tester,
        list([
          for (final f in [
            followUp('back@citusmail.test', returned: _now.toUtc()),
            followUp('waiting@citusmail.test'),
          ])
            FollowUpTile(row: FollowUpRow(f, null), controller: mail),
        ]),
      );
      expectWhole(tester, find.byType(FollowUpTile));
      expect(find.text('No reply yet'), findsOneWidget);
    });

    testWidgets('a follow-up at normal text: its badge beside the name where '
        'it fits, else above', (tester) async {
      FollowUpTimes.clock = () => _now;
      addTearDown(() => FollowUpTimes.clock = DateTime.now);
      final mail = controller();
      final back = followUp('back@citusmail.test', returned: _now.toUtc());
      final name = find.text('To Priya Raman');
      final badge = find.byType(NoReplyBadge);
      for (final (width, above) in [(320.0, true), (600.0, false)]) {
        await show(
          tester,
          Scaffold(
            body: ListView(
              children: [
                FollowUpTile(row: FollowUpRow(back, null), controller: mail),
              ],
            ),
          ),
          width: width,
          scale: 1,
        );
        final text = tester.renderObject<RenderParagraph>(
          find.descendant(of: name, matching: find.byType(RichText)),
        );
        expect(text.didExceedMaxLines, isFalse, reason: 'cut at $width');
        expect(
          tester.getRect(badge).bottom <= tester.getRect(name).top,
          above,
          reason: 'at $width',
        );
      }
    });

    testWidgets('page titles', (tester) async {
      seedAppointments(app.store, now: _now.toUtc());
      final title = find.byKey(const ValueKey('page-title'));
      for (final (width, scale, size) in [
        (320.0, 1.0, 24.0),
        (320.0, 2.0, null),
        (600.0, 2.0, 48.0),
      ]) {
        await show(
          tester,
          AppointmentsPage(controller: controller(), now: () => _now.toUtc()),
          width: width,
          scale: scale,
        );
        await settleMail(tester);
        expectWhole(tester, title, edge: 0);
        final drawn = tester.widget<Text>(title).textScaler!.scale(24);
        // Shrunk only where the word would break, and still large.
        expect(
          drawn,
          size ?? inExclusiveRange(32, 48),
          reason: '$width wide at $scale',
        );
      }
    });

    testWidgets('notices over a message', (tester) async {
      seedEvents(app.store, now: _now.toUtc());
      final message = app.store.messages
          .list(MessageQuery(accountIds: [app.store.accounts.all().first.id]))
          .first;
      SnoozeSheet.clock = FollowUpTimes.clock = () => _now;
      addTearDown(() => SnoozeSheet.clock = FollowUpTimes.clock = DateTime.now);
      final mail = controller();
      final notices = [
        BlockedNotice(
          controller: mail,
          block: BlockedSender(
            id: 1,
            kind: BlockKind.domain,
            value: 'news.example',
            since: _now,
          ),
        ),
        SnoozedNotice(
          controller: mail,
          message: message,
          until: DateTime(2026, 12, 23, 10),
        ),
        for (final returned in [null, _now.toUtc()])
          FollowUpNotice(
            controller: mail,
            message: message,
            followUp: followUp('sent@citusmail.test', returned: returned),
          ),
      ];
      await show(tester, list(notices));
      for (final notice in notices) {
        expectWhole(tester, find.byWidget(notice), edge: 4);
      }
    });
  });

  testWidgets('subscriptions and what comes up', (tester) async {
    await show(
      tester,
      list([
        SubscriptionTile(
          subscription: _subscription(
            'Paper Lantern Magazine',
            129900,
            next: DateTime.utc(2026, 11, 6),
          ),
          today: DateTime.utc(2026, 11, 4),
          soon: true,
          onSelect: () {},
        ),
        for (final days in [-3, 0, 12])
          ReminderTile(
            reminder: Reminder(
              kind: ReminderKind.billDue,
              company: 'fibre$days.example',
              name: 'Harbour Fibre Broadband',
              date: DateTime.utc(2026, 11, 4 + days),
              messageId: const MessageId(1),
              amount: const Money(129900, 'SGD'),
            ),
            now: _now,
            onOpen: () {},
            onDismiss: () {},
          ),
      ]),
    );
    expectWhole(tester, find.byType(SubscriptionTile));
    expectWhole(tester, find.byType(ReminderTile));
  });

  testWidgets('what subscriptions cost', (tester) async {
    final subscriptions = [
      _subscription(
        'Paper Lantern Magazine',
        12990,
        next: DateTime.utc(2026, 11, 6),
      ),
      _subscription('Streamly', 1998),
    ];
    Widget spend() => list([
      SubscriptionSpend(
        yearly: const Money(179856, 'SGD'),
        subscriptions: subscriptions,
        onSelect: (_) {},
        today: DateTime.utc(2026, 11, 4),
      ),
    ]);
    await show(tester, spend());
    // Its card has the padding.
    expectWhole(tester, find.byType(SubscriptionSpend), edge: 0);
    // The prices are not shrunk to fit.
    final yearly = find.descendant(
      of: find.byType(SpendFigure).first,
      matching: find.byType(FittedBox),
    );
    final price = find.descendant(of: yearly, matching: find.byType(Text));
    expect(
      tester.getRect(price).width,
      moreOrLessEquals(tester.getSize(price).width, epsilon: 0.5),
    );

    // Wide enough to stay on one line: the share still fits its column.
    await show(tester, spend(), width: 1440);
    expectWhole(tester, find.byType(SubscriptionSpend), edge: 0);
  });

  testWidgets('the times to snooze, send later or be reminded', (tester) async {
    SnoozeSheet.clock = () => _now;
    SendLaterTimes.clock = () => _now;
    FollowUpTimes.clock = () => _now;
    addTearDown(() {
      SnoozeSheet.clock = DateTime.now;
      SendLaterTimes.clock = DateTime.now;
      FollowUpTimes.clock = DateTime.now;
    });
    for (final pick in <Future<Object?> Function(BuildContext)>[
      SnoozeSheet.pick,
      SendLaterSheet.pick,
      FollowUpSheet.pick,
    ]) {
      await show(
        tester,
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => pick(context),
              child: const Text('Open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      final times = find.byType(TimeChoiceTile);
      expectWhole(tester, times);
      // The time follows its own label.
      final row = tester.widget<TimeChoiceTile>(times.first);
      Finder text(String text) =>
          find.descendant(of: times.first, matching: find.text(text));
      final label = tester.getRect(text(row.label));
      final time = tester.getRect(text(row.time));
      expect(time.top, greaterThanOrEqualTo(label.bottom));
      expect(time.left, label.left);
      Navigator.pop(tester.element(times.first));
      await tester.pumpAndSettle();
    }
  });

  testWidgets('what was left out', (tester) async {
    await show(
      tester,
      list([
        LeftOutList(
          marked: 'not a booking',
          plural: 'bookings',
          open: true,
          onToggle: () {},
          items: [
            (
              leading: const Icon(Icons.hotel),
              title: 'Harbour View Hotel',
              about: 'Your stay on Thursday 12 November',
              learned: false,
              onListAgain: () {},
            ),
          ],
        ),
      ]),
    );
    expectWhole(tester, find.byType(StackingTile));
  });

  testWidgets('a long menu item wraps', (tester) async {
    await show(
      tester,
      Scaffold(
        body: CitusMenuButton(
          tooltip: 'More',
          items: [
            CitusMenuItem(
              icon: Icons.add,
              onSelected: () {},
              child: const Text('Write a new sign-off for work mail'),
            ),
          ],
        ),
      ),
    );
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    expectWhole(tester, find.byType(CitusMenuItem));
  });

  testWidgets('the facts of a detail page', (tester) async {
    await show(
      tester,
      Scaffold(
        body: DetailHeader(
          leading: const SizedBox.square(dimension: 44),
          title: 'Delivered Wed, Dec 30',
          subtitle: 'Last news Wed, Dec 30',
          facts: [
            const DetailFact(label: 'Carrier', value: 'Ninja Van'),
            DetailFact(
              label: 'Reference',
              value: '418822',
              trailing: CitusButton.icon(
                tooltip: 'Copy',
                icon: Icons.copy,
                onPressed: () {},
              ),
            ),
            const DetailFact.wide(label: 'Booked with', value: 'Ember Lane'),
          ],
        ),
      ),
    );
    expectWhole(tester, find.byType(DetailHeader));

    // Beside each other in a wide window, the label still whole.
    await show(
      tester,
      const Scaffold(
        body: DetailFact(label: 'Reference', value: '418822'),
      ),
      width: 1440,
    );
    expectWhole(tester, find.byType(DetailFact), edge: 0);
    expect(
      tester.getTopLeft(find.text('Reference')).dy,
      tester.getTopLeft(find.text('418822')).dy,
    );
  });

  testWidgets('a tile is laid out as a ListTile at normal text', (
    tester,
  ) async {
    const padding = EdgeInsets.fromLTRB(16, 6, 8, 6);
    const leading = SizedBox(width: 40, height: 48);
    const trailing = Text('S\$29.96');
    const title = Text('Paper Lantern Magazine');
    for (final subtitle in [
      null,
      const Text('Monthly'),
      const Text('Monthly · Next charge about Fri, 6 Nov 2026, or later'),
    ]) {
      final rects = <List<Rect>>[];
      for (final tile in [
        ListTile(
          contentPadding: padding,
          leading: leading,
          title: title,
          subtitle: subtitle,
          trailing: trailing,
          onTap: () {},
        ),
        StackingTile(
          contentPadding: padding,
          leading: leading,
          title: title,
          subtitle: subtitle,
          trailing: trailing,
          onTap: () {},
        ),
      ]) {
        await show(tester, list([tile]), scale: 1);
        rects.add([
          for (final part in [tile, leading, title, ?subtitle, trailing])
            tester.getRect(find.byWidget(part)),
        ]);
      }
      expect(rects.last, rects.first);
    }
  });
}
