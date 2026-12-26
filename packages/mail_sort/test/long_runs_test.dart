// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:mail_sort/mail_sort.dart';
import 'package:mail_store/mail_store.dart';
import 'package:test/test.dart';

/// The least time of [runs] runs of [work], in microseconds.
int _best(int runs, void Function() work) {
  var best = 1 << 62;
  for (var i = 0; i < runs; i++) {
    final watch = Stopwatch()..start();
    work();
    if (watch.elapsedMicroseconds < best) best = watch.elapsedMicroseconds;
  }
  return best;
}

/// Eight times the length takes about eight times as long; were the length
/// squared, 64 times. Between them, with room for a busy machine.
void _expectLinear(void Function(int length) work, {int from = 2000}) {
  work(from);
  final short = _best(3, () => work(from));
  final long = _best(1, () => work(from * 8));
  expect(long, lessThan(short * 24 + 250000));
}

AppointmentEmail _appointment(String senderName) => AppointmentEmail(
  messageId: const MessageId(1),
  sender: 'brightsmile.example',
  senderName: senderName,
  subject: 'Your appointment is confirmed',
  text: 'Your appointment is confirmed for 12 November 2026 at 3:00 pm.',
  at: DateTime.utc(2026, 11),
);

void main() {
  group('a long run inside a line takes its length in time', () {
    test('in a venue', () {
      _expectLinear((n) => EventText.venueIn('Venue: ${'.' * n}x'));
    });

    test('in an event title', () {
      _expectLinear((n) => EventText.titleIn('', 'Event: ${'.' * n}x'));
    });

    test('in a service', () {
      _expectLinear((n) => AppointmentText.serviceIn('Service: ${'.' * n}x'));
    });

    test('in a sender name', () {
      _expectLinear(
        (n) => AppointmentFinder.find([_appointment('Mia${'-' * n}x')]),
      );
    });

    for (final (what, space) in [('spaces', ' '), ('hard spaces', '\u00A0')]) {
      test('of $what where a link may follow an address', () {
        _expectLinear(
          (n) => AppointmentText.placeIn('a${space * n}x'),
          from: 100,
        );
      });
    }
  });

  group('the ends are cut as before', () {
    for (final (written, place) in [
      ('1 High Street.', '1 High Street'),
      ('1 High Street ., ;:', '1 High Street'),
      ('St. Mary: Hall 2', 'St. Mary: Hall 2'),
      ('1 High Street (view map)', '1 High Street'),
      ('1 High Street  [ See on Google Maps', '1 High Street'),
      ('1 High Street | get directions here', '1 High Street'),
      ('1 High Street get directions', '1 High Street'),
      ('1 High Street(open the map)', '1 High Street'),
      ('1 Mapview Street', '1 Mapview Street'),
    ]) {
      test('of the place "$written"', () {
        expect(AppointmentText.placeIn('Where: $written'), place);
        expect(EventText.venueIn('Where: $written'), place);
      });
    }

    for (final (written, name) in [
      ('Mia - Appointments', 'Mia'),
      ('Bookings | Mia', 'Mia'),
      ('Hair-by-Mia', 'Hair-by-Mia'),
    ]) {
      test('of the sender name "$written"', () {
        final found = AppointmentFinder.find([_appointment(written)]);
        expect(found.single.business, name);
      });
    }
  });

  group('far too long', () {
    test('a sender name of 200 characters is a name, one of 201 is not', () {
      expect(SubscriptionFinder.companyName('A' * 200), 'A' * 200);
      expect(SubscriptionFinder.companyName('A' * 201), isNull);
    });

    test('only the first 500 characters of a subject give a title', () {
      String subject(int spaces) => '${' ' * spaces}Harbour Walk';
      expect(EventText.titleOfSubject(subject(488)), 'Harbour Walk');
      expect(EventText.titleOfSubject(subject(489)), 'Harbour Wal');
    });
  });
}
