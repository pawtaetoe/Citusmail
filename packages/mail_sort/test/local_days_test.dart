// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:io';

import 'package:mail_sort/mail_sort.dart';
import 'package:mail_store/mail_store.dart';
import 'package:test/test.dart';

// The local zone is fixed per process, so each zone runs in a child
// `dart test` of this file with TZ set.
const _zoneVariable = 'MAIL_SORT_TEST_ZONE';

// Printed by a child whose TZ did not set the local zone.
const _zoneNotSet = 'MAIL_SORT_ZONE_NOT_SET';

// Each zone's offset on 1 July 2026, and the Sundays it starts and
// leaves summer time.
const _zones = {
  'Europe/London': (
    summer: Duration(hours: 1),
    springForward: (2026, 3, 29),
    fallBack: (2026, 10, 25),
  ),
  'America/New_York': (
    summer: Duration(hours: -4),
    springForward: (2026, 3, 8),
    fallBack: (2026, 11, 1),
  ),
  'Asia/Singapore': (
    summer: Duration(hours: 8),
    springForward: null,
    fallBack: null,
  ),
};

void main() {
  final zone = Platform.environment[_zoneVariable];
  if (zone == null) {
    _runZones();
    return;
  }

  if (DateTime(2026, 7, 1).timeZoneOffset != _zones[zone]!.summer) {
    test('the zone is in effect', () => stdout.writeln(_zoneNotSet));
    return;
  }

  final fallBack = _zones[zone]!.fallBack;
  if (fallBack != null) {
    final (y, m, d) = fallBack;
    test('delivery dates on the day summer time ends', () {
      final sent = DateTime(y, m, d, 9);
      DateTime? e(String text) => DeliveryFinder.expectedIn(text, sent);
      expect(e('Arriving tomorrow'), DateTime(y, m, d + 1));
      expect(e('Arriving Friday'), DateTime(y, m, d + 5));
      expect(e('Arriving today'), DateTime(y, m, d));
    });
  }

  final springForward = _zones[zone]!.springForward;
  if (springForward != null) {
    test('days between dates across the 23-hour day', () {
      final (y, m, d) = springForward;
      expect(DueDates.daysBetween(DateTime(y, m, d), DateTime(y, m, d + 1)), 1);
      expect(
        DueDates.daysBetween(DateTime(y, m, d - 1, 12), DateTime(y, m, d + 1)),
        2,
      );
      expect(DueDates.daysBetween(DateTime(y, m, d, 23), DateTime(y, m, d)), 0);
      expect(
        DueDates.daysBetween(DateTime(y, m, d + 1), DateTime(y, m, d - 1)),
        -2,
      );
    });
  }

  test('appointment zones by the written day, not the local one', () {
    // US summer time ends on Sunday 1 Nov 2026.
    Duration? offset(String text) => AppointmentText.momentsIn(
      text,
      DateTime.utc(2026, 10, 20),
    ).firstOrNull?.start.offset;
    expect(
      offset('Saturday 31 October 2026 at 9:00 AM Eastern Time'),
      const Duration(hours: -4),
    );
    expect(
      offset('Sunday 1 November 2026 at 9:00 AM Eastern Time'),
      const Duration(hours: -5),
    );
  });

  // A labelled date up to the day before the local day of sending.
  String? eventDay(String text, DateTime sent) =>
      EventText.whenIn(text, sent)?.start.wall.toIso8601String();

  if (zone == 'Asia/Singapore') {
    test('event dates from the local day, ahead of UTC', () {
      // 04:00 on Tuesday 10 Nov in Singapore, still 9 Nov in UTC.
      final sent = DateTime.utc(2026, 11, 9, 20);
      expect(
        eventDay('Date: Monday 9 November 2026\n', sent),
        startsWith('2026-11-09'),
      );
      expect(eventDay('Date: Sunday 8 November 2026\n', sent), isNull);
    });

    test('trip and appointment dates from the local day, ahead of UTC', () {
      // 04:00 on Friday 1 Jan 2027 in Singapore, still 31 Dec in UTC.
      final sent = DateTime.utc(2026, 12, 31, 20);
      DateTime? day(String text) => TripText.datesIn(text, sent).first.day;
      expect(day('Check-in: 29 Dec'), DateTime(2027, 12, 29));
      expect(day('Check-in: 30 Dec'), DateTime(2026, 12, 30));
      expect(
        AppointmentText.momentsIn(
          'See you tomorrow at 3pm',
          sent,
        ).first.start.wall,
        DateTime.utc(2027, 1, 2, 15),
      );
    });

    test('subscription dates from the local day, ahead of UTC', () {
      // 07:00 on Tuesday 10 Nov in Singapore, still 9 Nov in UTC.
      final sent = DateTime.utc(2026, 11, 9, 23);
      DateTime? renews(String day) => SubscriptionFinder.renewalDateIn(
        'Your plan renews on $day November 2026.',
        sent,
      );
      expect(renews('10'), isNull);
      expect(renews('11'), DateTime.utc(2026, 11, 11));
      expect(
        SubscriptionFinder.endDateIn(
          'You keep access until 9 November 2026.',
          sent,
        ),
        isNull,
      );
    });
  }

  if (zone == 'America/New_York') {
    test('event dates from the local day, behind UTC', () {
      // 21:00 on Monday 9 Nov in New York, already 10 Nov in UTC.
      final sent = DateTime.utc(2026, 11, 10, 2);
      expect(
        eventDay('Date: Sunday 8 November 2026\n', sent),
        startsWith('2026-11-08'),
      );
      expect(eventDay('Date: Saturday 7 November 2026\n', sent), isNull);
    });

    test('trip and appointment dates from the local day, behind UTC', () {
      // 22:00 on Thursday 31 Dec in New York, already 1 Jan 2027 in UTC.
      final sent = DateTime.utc(2027, 1, 1, 3);
      DateTime? day(String text) => TripText.datesIn(text, sent).first.day;
      expect(day('Check-in: 28 Dec'), DateTime(2027, 12, 28));
      expect(day('Check-in: 29 Dec'), DateTime(2026, 12, 29));
      expect(
        AppointmentText.momentsIn(
          'See you tomorrow at 3pm',
          sent,
        ).first.start.wall,
        DateTime.utc(2027, 1, 1, 15),
      );
    });

    test('days to a subscription\'s next charge, behind UTC', () {
      final s = Subscription(
        company: 'streamly.example',
        name: 'Streamly',
        records: const [],
        cadence: Cadence.monthly,
        amount: null,
        status: SubscriptionStatus.active,
        nextCharge: DateTime.utc(2026, 11, 11),
      );
      // 15:00 and 23:30 on 10 Nov in New York, already 11 Nov in UTC.
      expect(s.daysToNextCharge(DateTime(2026, 11, 10, 15)), 1);
      expect(s.daysToNextCharge(DateTime(2026, 11, 10, 23, 30)), 1);
      expect(s.daysToNextCharge(DateTime(2026, 11, 11, 8)), 0);
      expect(s.daysToNextCharge(DateTime(2026, 11, 12)), -1);
    });

    test('a next charge is the local day of the receipt, behind UTC', () {
      // 21:00 on the 9th in New York, already the 10th in UTC.
      final found = SubscriptionFinder.find([
        for (final (i, m) in [8, 9, 10].indexed)
          SubscriptionEmail(
            messageId: MessageId(i + 1),
            company: 'streamly.example',
            senderName: 'Streamly',
            subject: 'Your Streamly receipt',
            text: 'Your membership has been renewed. Total \$12.99',
            at: DateTime.utc(2026, m, 10, 1),
          ),
      ], now: DateTime(2026, 10, 20, 12));
      expect(found.single.nextCharge, DateTime.utc(2026, 11, 9));
    });

    test('subscription dates from the local day, behind UTC', () {
      // 21:00 on Monday 9 Nov in New York, already 10 Nov in UTC.
      final sent = DateTime.utc(2026, 11, 10, 2);
      DateTime? renews(String day) => SubscriptionFinder.renewalDateIn(
        'Your plan renews on $day November 2026.',
        sent,
      );
      expect(renews('9'), isNull);
      expect(renews('10'), DateTime.utc(2026, 11, 10));
      expect(
        SubscriptionFinder.endDateIn(
          'You keep access until 9 November 2026.',
          sent,
        ),
        DateTime.utc(2026, 11, 9),
      );
    });
  }
}

// Runs this file once per zone in a child `dart test`.
void _runZones() {
  final dart = Platform.resolvedExecutable;
  final name = dart.split(Platform.pathSeparator).last;
  final String? skip;
  if (Platform.isWindows) {
    skip = 'TZ does not set the zone on Windows';
  } else if (name != 'dart') {
    skip = 'Needs `dart test`, not $name';
  } else {
    skip = null;
  }
  for (final z in _zones.keys) {
    test(
      'local days in $z',
      () async {
        final ProcessResult run;
        try {
          run = await Process.run(
            dart,
            ['test', '--reporter', 'expanded', 'test/local_days_test.dart'],
            environment: {_zoneVariable: z, 'TZ': z},
          );
        } on ProcessException catch (e) {
          markTestSkipped('Cannot start $dart: ${e.message}');
          return;
        }
        if ('${run.stdout}'.contains(_zoneNotSet)) {
          markTestSkipped('TZ=$z does not set the local zone here');
          return;
        }
        expect(run.exitCode, 0, reason: '${run.stdout}${run.stderr}');
      },
      skip: skip ?? false,
      timeout: const Timeout(Duration(minutes: 3)),
    );
  }
}
