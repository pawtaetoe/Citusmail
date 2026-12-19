// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:mail_protocol/mail_protocol.dart';
import 'package:test/test.dart';

VacationReply _reply({
  bool on = true,
  String subject = 'Away',
  String message = 'Back soon.',
  DateTime? start,
  DateTime? end,
}) => VacationReply(
  on: on,
  subject: subject,
  message: message,
  start: start,
  end: end,
);

void main() {
  group('SieveString', () {
    test('quotes and reads back backslash and quote', () {
      const value = r'say "hi" \o/';
      final quoted = SieveString.quote(value);
      expect(quoted, r'"say \"hi\" \\o/"');
      expect(SieveString.read(quoted, 0), (value, quoted.length));
    });

    test('one line: line breaks and tabs become spaces', () {
      expect(SieveString.quote('a\r\nb\tc'), '"a  b c"');
    });

    test('multiline: line breaks kept as CRLF, tab kept', () {
      expect(
        SieveString.quote('a\nb\r\nc\rd\te\x00', multiline: true),
        '"a\r\nb\r\nc\r\nd\te "',
      );
    });

    test('read: an undefined escape is the bare character', () {
      expect(SieveString.read(r'"a\qb" rest', 0), ('aqb', 6));
    });

    test('read: unterminated string', () {
      expect(() => SieveString.read('"abc', 0), throwsFormatException);
    });
  });

  group('VacationReply', () {
    test('dates are calendar days', () {
      final r = _reply(start: DateTime(2026, 12, 20, 15, 30));
      expect(r.start, DateTime(2026, 12, 20));
    });

    test('end on the start day is allowed; before it is not', () {
      expect(
        _reply(start: DateTime(2026, 12, 20), end: DateTime(2026, 12, 20, 9)),
        isA<VacationReply>(),
      );
      expect(
        () =>
            _reply(start: DateTime(2026, 12, 20), end: DateTime(2026, 12, 19)),
        throwsArgumentError,
      );
    });
  });

  group('SieveVacation.apply', () {
    test('into an empty script, no dates', () {
      expect(
        SieveVacation.apply('', _reply(), addresses: ['alice@citusmail.test']),
        'require ["vacation"]; # Citusmail out-of-office reply\r\n'
        '# Citusmail out-of-office reply: begin\r\n'
        'if true {\r\n'
        '  vacation :days 1 :addresses ["alice@citusmail.test"] '
        ':subject "Away"\r\n'
        '    "Back soon.";\r\n'
        '}\r\n'
        '# Citusmail out-of-office reply: end\r\n',
      );
    });

    test('dates are read in the given zone, both ends inclusive', () {
      final script = SieveVacation.apply(
        '',
        _reply(start: DateTime(2026, 12, 20), end: DateTime(2027, 1, 3)),
        zone: const Duration(hours: 8),
      );
      expect(
        script,
        startsWith(
          'require ["vacation", "date", "relational"]; '
          '# Citusmail out-of-office reply\r\n',
        ),
      );
      expect(
        script,
        contains(
          'if allof (currentdate :zone "+0800" :value "ge" "date" '
          '"2026-12-20", currentdate :zone "+0800" :value "le" "date" '
          '"2027-01-03") {\r\n',
        ),
      );
    });

    test('negative and half-hour zones; only an end date', () {
      final script = SieveVacation.apply(
        '',
        _reply(end: DateTime(2027, 1, 3)),
        zone: const Duration(hours: -3, minutes: -30),
      );
      expect(
        script,
        contains(
          'if allof (currentdate :zone "-0330" :value "le" "date" '
          '"2027-01-03") {',
        ),
      );
    });

    test('off: kept under if false, no date extensions', () {
      final script = SieveVacation.apply(
        '',
        _reply(on: false, start: DateTime(2026, 12, 20)),
      );
      expect(script, startsWith('require ["vacation"];'));
      expect(script, contains('if false {\r\n'));
      expect(script, isNot(contains('currentdate')));
    });

    test("goes after the script's requires; the rest is unchanged", () {
      const user =
          '# My rules\r\n'
          'require ["fileinto", "imap4flags"]; # sorting\r\n'
          'require "body";\r\n'
          '\r\n'
          'if header :contains "subject" "a;b" {\r\n'
          '  fileinto "A";\r\n'
          '}\r\n';
      final script = SieveVacation.apply(user, _reply());
      final rule = script.indexOf('# Citusmail out-of-office reply: begin');
      expect(script.indexOf('require "body";'), lessThan(rule));
      expect(script.indexOf('if header'), greaterThan(rule));
      expect(script, startsWith('require ["vacation"];'));
      expect(SieveVacation.strip(script), user);
    });

    test('a quoted semicolon in a require does not end it early', () {
      const user = 'require ["fileinto", "x;y"];\r\nkeep;\r\n';
      final script = SieveVacation.apply(user, _reply());
      expect(
        script.indexOf('"x;y"];'),
        lessThan(script.indexOf('out-of-office reply: begin')),
      );
      expect(SieveVacation.strip(script), user);
    });

    test('replaces an earlier reply rather than adding a second', () {
      final once = SieveVacation.apply('keep;\r\n', _reply(subject: 'One'));
      final twice = SieveVacation.apply(once, _reply(subject: 'Two'));
      expect(RegExp('vacation :days').allMatches(twice), hasLength(1));
      expect(RegExp(r'require \["vacation"\]').allMatches(twice), hasLength(1));
      expect(SieveVacation.parse(twice)!.subject, 'Two');
    });

    test('null takes it out', () {
      final script = SieveVacation.apply('keep;\r\n', _reply());
      expect(SieveVacation.apply(script, null), 'keep;\r\n');
    });
  });

  group('SieveVacation.parse', () {
    test('round trip: quotes, backslashes, several lines, dates', () {
      final reply = _reply(
        subject: r'Out "until" Monday \ back',
        message: 'Hi,\n\nI am away. Ask "Bob".\nC:\\temp\n-- \nAlice',
        start: DateTime(2026, 12, 20),
        end: DateTime(2027, 1, 3),
      );
      final script = SieveVacation.apply(
        'require "fileinto";\r\nkeep;\r\n',
        reply,
        addresses: ['alice@citusmail.test', 'a"b@citusmail.test'],
        zone: const Duration(hours: 8),
      );
      expect(SieveVacation.parse(script), reply);
    });

    test('off, with no dates', () {
      final reply = _reply(on: false);
      expect(SieveVacation.parse(SieveVacation.apply('', reply)), reply);
    });

    test('the subject is one line', () {
      final script = SieveVacation.apply('', _reply(subject: 'a\nb'));
      expect(SieveVacation.parse(script)!.subject, 'a b');
    });

    test('no reply in the script', () {
      expect(SieveVacation.parse('require "vacation";\r\nkeep;\r\n'), isNull);
      expect(SieveVacation.parse(''), isNull);
    });

    test('a reply without a :subject reads as an empty subject', () {
      const script =
          '# Citusmail out-of-office reply: begin\r\n'
          'if true {\r\n'
          '  vacation :days 3 "Away.";\r\n'
          '}\r\n'
          '# Citusmail out-of-office reply: end\r\n';
      expect(
        SieveVacation.parse(script),
        _reply(subject: '', message: 'Away.'),
      );
    });
  });

  group('SieveVacation.carry', () {
    test('moves the reply into a rewritten script, as it is', () {
      final old = SieveVacation.apply(
        'require "fileinto";\r\nif true { fileinto "Old"; }\r\n',
        _reply(start: DateTime(2026, 12, 20)),
        zone: const Duration(hours: 8),
      );
      const fresh = 'require "fileinto";\r\nif true { fileinto "New"; }\r\n';
      final carried = SieveVacation.carry(from: old, into: fresh);
      expect(SieveVacation.strip(carried), fresh);
      expect(SieveVacation.parse(carried), SieveVacation.parse(old));
      expect(carried, contains(':zone "+0800"'));
    });

    test('nothing to carry: unchanged', () {
      expect(SieveVacation.carry(from: 'keep;', into: 'stop;'), 'stop;');
    });

    test('into nothing: the reply alone', () {
      final old = SieveVacation.apply('keep;\r\n', _reply());
      expect(
        SieveVacation.carry(from: old, into: ''),
        SieveVacation.apply('', _reply()),
      );
    });
  });
}
