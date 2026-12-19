// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:io';

import 'package:mail_sort/mail_sort.dart';
import 'package:test/test.dart';

// The local zone is fixed per process, so each zone runs in a child
// `dart test` of this file with TZ set.
const _zoneVariable = 'MAIL_SORT_TEST_ZONE';

// Printed by a child whose TZ did not set the local zone.
const _zoneNotSet = 'MAIL_SORT_ZONE_NOT_SET';

// Each zone's offset on 1 July 2026, and the Sunday it leaves summer time.
const _zones = {
  'Europe/London': (summer: Duration(hours: 1), fallBack: (2026, 10, 25)),
  'America/New_York': (summer: Duration(hours: -4), fallBack: (2026, 11, 1)),
  'Asia/Singapore': (summer: Duration(hours: 8), fallBack: null),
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
