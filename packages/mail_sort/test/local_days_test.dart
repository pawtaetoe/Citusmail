// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:io';

import 'package:mail_sort/mail_sort.dart';
import 'package:test/test.dart';

// The local zone is fixed per process, so each zone runs in a child
// `dart test` of this file with TZ set.
const _zoneVariable = 'MAIL_SORT_TEST_ZONE';

// The Sunday each zone leaves summer time in 2026.
const _zones = {
  'Europe/London': (2026, 10, 25),
  'America/New_York': (2026, 11, 1),
  'Asia/Singapore': null,
};

void main() {
  final zone = Platform.environment[_zoneVariable];
  if (zone == null) {
    for (final z in _zones.keys) {
      test(
        'local days in $z',
        () async {
          final run = await Process.run(
            Platform.resolvedExecutable,
            ['test', 'test/local_days_test.dart'],
            environment: {_zoneVariable: z, 'TZ': z},
          );
          expect(run.exitCode, 0, reason: '${run.stdout}${run.stderr}');
        },
        skip: Platform.isWindows ? 'TZ does not set the zone' : false,
        timeout: const Timeout(Duration(minutes: 3)),
      );
    }
    return;
  }

  test('the zone is in effect', () {
    expect(DateTime(2026, 7, 1).timeZoneName, isNot('UTC'));
  });

  final fallBack = _zones[zone];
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
  }
}
