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
/// squared, 64 times. Between them, with room for a busy machine; more
/// [longRuns] make a stalled one count less.
void _expectLinear(
  void Function(int length) work, {
  int from = 2000,
  int longRuns = 1,
}) {
  work(from);
  final short = _best(3, () => work(from));
  final long = _best(longRuns, () => work(from * 8));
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

final _sent = DateTime.utc(2026, 11);

TripEmail _trip(String subject, String text) => TripEmail(
  messageId: const MessageId(1),
  sender: 'example.com',
  senderName: 'Example',
  subject: subject,
  text: text,
  at: _sent,
);

SubscriptionEmail _bill(String subject) => SubscriptionEmail(
  messageId: const MessageId(1),
  company: 'example.com',
  senderName: 'Example',
  subject: subject,
  text: '',
  at: _sent,
);

AccountEmail _account(String senderName) => AccountEmail(
  messageId: const MessageId(1),
  company: 'example.com',
  senderName: senderName,
  subject: 'Welcome to Example',
  text: 'Your account has been created. Verify your email address.',
  at: _sent,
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

    for (final (what, run) in [('digits', '1234'), ('digit groups', '123 ')]) {
      test('of $what where an amount may be', () {
        _expectLinear(
          (n) => SubscriptionFinder.amountIn('Total: ${run * (n ~/ 4)}x'),
          from: 1000,
        );
      });
      test('of $what after a currency', () {
        _expectLinear(
          (n) => SubscriptionFinder.amountIn('Total: \$${run * (n ~/ 4)}4567x'),
          from: 1000,
          longRuns: 10,
        );
      });
    }

    for (final (what, isOffer) in [
      ('travel', TripText.notABooking),
      ('event', EventText.notAnEvent),
      ('appointment', AppointmentText.notAnAppointment),
    ]) {
      test('of digits in the subject of $what mail', () {
        _expectLinear((n) => isOffer.hasMatch('${'1' * n}x'));
      });
    }

    for (final (label, from, read) in <(String, int, Object? Function(String))>[
      ('Booking reference:', 100, TripText.referencesIn),
      ('Itinerary', 20, TripText.referencesIn),
      ('Tracking number', 20, DeliveryFinder.trackingNumbersIn),
      ('Order', 20, DeliveryFinder.orderNumberIn),
    ]) {
      for (final (what, run) in [
        ('spaces', '  '),
        ('hard spaces', '\u00A0\u00A0'),
        ('hard spaces on lines of their own', '\n\u00A0'),
      ]) {
        test('of $what after "$label"', () {
          _expectLinear((n) => read('$label${run * (n ~/ 2)}!'), from: from);
        });
      }
    }

    test('of spaces after "Appointment ID:"', () {
      _expectLinear(
        (n) => AppointmentText.referenceIn('Appointment ID:${' ' * n}!'),
      );
    });

    test('of spaces after "Account number"', () {
      _expectLinear(
        (n) => SubscriptionFinder.lineOf(_bill('Account number${' ' * n}!')),
        from: 200,
      );
    });

    test('of spaces after "number" alone', () {
      _expectLinear(
        (n) => SubscriptionFinder.lineOf(_bill('Your number${' ' * n}!')),
      );
    });

    test('of spaces in the name an account is under', () {
      _expectLinear(
        (n) => AccountFinder.find([_account('Mia${' ' * n}x')]),
        from: 100,
      );
    });

    test('of spaces between two times', () {
      _expectLinear(
        (n) => EventText.whenIn(
          '12 Nov 2026 15:00${' ' * n}x 12 Nov 2026 17:00',
          _sent,
        ),
      );
    });

    test('of empty lines where a start time may be', () {
      _expectLinear((n) => EventText.whenIn('${'\n' * n}x', _sent));
    });

    for (final (what, end) in [
      ('carriage returns', '\r'),
      ('line separators', '\u2028'),
      ('paragraph separators', '\u2029'),
    ]) {
      test('of $what where a start time may be', () {
        _expectLinear((n) => EventText.whenIn('${end * n}x', _sent));
      });
    }

    for (final (what, text) in <(String, String Function(int))>[
      ('of capitals', (n) => 'A' * n),
      (
        'of spaces before a station',
        (n) => 'London${' ' * n}Euston to Manchester Piccadilly',
      ),
      (
        'of slashes in a station',
        (n) => 'London${'/' * n}x to Manchester Piccadilly',
      ),
    ]) {
      test('$what in a train ticket', () {
        _expectLinear(
          (n) => TripFinder.read(
            _trip(
              'Your train ticket',
              'Your train ticket is confirmed.\nBooking reference: K7XQ2M\n'
                  'Sat, 12 Dec 2026\n08:00 10:30\n${text(n)}\n',
            ),
          ),
          from: 1000,
        );
      });
    }

    for (final (what, text) in <(String, String Function(int))>[
      ('of capitals', (n) => 'A' * n),
      ('of spaces', (n) => '${' ' * n}x'),
      ('of tabs', (n) => '${'\t' * n}x'),
      ('of spaces and tabs', (n) => '${' \t' * (n ~/ 2)}x'),
      ('of tabs and spaces', (n) => '${'\t ' * (n ~/ 2)}x'),
      ('of two tabs and a space', (n) => '${'\t \t' * (n ~/ 3)}x'),
      ('of two spaces and a tab', (n) => '${'  \t' * (n ~/ 3)}x'),
      ('of spaces after an airport', (n) => 'Changi Airport${' ' * n}Tax'),
    ]) {
      test('$what between two flights', () {
        _expectLinear(
          (n) => TripText.flightsIn(
            'Your flight TR 808\n12 Dec 2026\nDepart 01:30\n${text(n)}\n'
            'Changi Airport\t05:00\nYour flight TR 809\nNarita Airport\n'
            '12 Dec 2026\n07:10\n',
            sent: _sent,
          ),
        );
      });
    }

    for (final (what, text) in <(String, String Function(int))>[
      (
        'of dashes above',
        (n) => '${'-' * n}x\nFrom: Mia\nSubject: Hello\n\nHi',
      ),
      (
        'of letters in the sender of',
        (n) => 'From: ${'a' * n}\nSubject: Hello\n\nHi',
      ),
      (
        'of spaces in the sender of',
        (n) => 'From: Mia${' ' * n}x\nSubject: Hello\n\nHi',
      ),
    ]) {
      test('$what a forwarded email', () {
        // Only the first 5,500 characters are read, so read them often.
        _expectLinear((n) {
          for (var i = 0; i < 20; i++) {
            Forwards.unwrap('Fw: Hello', text(n));
          }
        }, from: 600);
      });
    }

    for (final (start, from) in [
      ('Your booking at Mia', 100),
      ('Your booking at the Mia', 1500),
      ('Mia', 1000),
      ('Mia:', 100),
    ]) {
      test('of spaces after "$start" in the subject of a stay', () {
        _expectLinear(
          (n) => TripText.stayIn(
            _trip(
              '$start${' ' * n}x',
              'Check-in: 13 November 2026\nCheck-out: 15 November 2026\n',
            ),
          ),
          from: from,
        );
      });
    }
  });

  group('amounts are read as before', () {
    for (final (written, cents) in [
      ('123456789012345 USD', null),
      ('1234567,890 USD', 56789000),
      ('1 234 567,89 EUR', null),
      ('234 567,89 EUR', 23456789),
      ('1000000 USD', 100000000),
      ('1000001 USD', null),
      ('100 200 300 400 500 600 700 800 USD', null),
    ]) {
      test('of "$written"', () {
        expect(SubscriptionFinder.amountIn(written)?.minor, cents);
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
