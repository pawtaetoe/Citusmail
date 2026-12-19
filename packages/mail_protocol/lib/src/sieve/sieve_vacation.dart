// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

/// An out-of-office reply: what it says, and from and to which day.
final class VacationReply {
  VacationReply({
    required this.on,
    required this.subject,
    required this.message,
    DateTime? start,
    DateTime? end,
  }) : start = _day(start),
       end = _day(end) {
    if (this.start case final s? when this.end?.isBefore(s) ?? false) {
      throw ArgumentError.value(end, 'end', 'before the start');
    }
  }

  final bool on;
  final String subject;
  final String message;

  /// First day it is sent (a calendar day); null: from now.
  final DateTime? start;

  /// Last day it is sent; null: until turned off.
  final DateTime? end;

  bool get dated => start != null || end != null;

  static DateTime? _day(DateTime? at) =>
      at == null ? null : DateTime(at.year, at.month, at.day);

  @override
  bool operator ==(Object other) =>
      other is VacationReply &&
      other.on == on &&
      other.subject == subject &&
      other.message == message &&
      other.start == start &&
      other.end == end;

  @override
  int get hashCode => Object.hash(on, subject, message, start, end);

  @override
  String toString() =>
      'VacationReply(${on ? 'on' : 'off'}, $subject, $start – $end)';
}

/// The out-of-office reply as a marked part of a Sieve script (RFC 5230
/// vacation; RFC 5260 dates), put into the script the server runs
/// without touching the rest of it.
///
/// Two marked pieces: a `require` line at the very top, and the rule
/// right after the script's own `require`s, so it runs before any of the
/// script's rules can `stop`. Turned off, the rule stays (under
/// `if false`) so its text is kept on the server.
abstract final class SieveVacation {
  /// The Sieve extension the server must offer.
  static const extension = 'vacation';

  /// Extensions dates also need.
  static const dateExtensions = {'date', 'relational'};

  static const _mark = '# Citusmail out-of-office reply';
  static const _begin = '$_mark: begin';
  static const _end = '$_mark: end';

  /// Each sender gets the reply at most once in this many days.
  static const days = 1;

  /// The two marked pieces for [reply]: the `require` line and the rule.
  /// [addresses] are the account's own (replies go only to mail sent to
  /// them); [zone] is the user's UTC offset, which dates are read in.
  static ({String require, String rule}) _pieces(
    VacationReply reply, {
    required List<String> addresses,
    required Duration zone,
  }) {
    final dated = reply.on && reply.dated;
    final requires = ['vacation', if (dated) ...dateExtensions];
    final tests = [
      if (reply.start case final s?) _dateTest('ge', s, zone),
      if (reply.end case final e?) _dateTest('le', e, zone),
    ];
    final condition = !reply.on
        ? 'false'
        : tests.isEmpty
        ? 'true'
        : 'allof (${tests.join(', ')})';
    final out = StringBuffer()
      ..write('$_begin\r\n')
      ..write('if $condition {\r\n')
      ..write('  vacation :days $days')
      ..write(
        addresses.isEmpty
            ? ''
            : ' :addresses [${addresses.map(SieveString.quote).join(', ')}]',
      )
      ..write(' :subject ${SieveString.quote(reply.subject)}\r\n')
      ..write('    ${SieveString.quote(reply.message, multiline: true)};\r\n')
      ..write('}\r\n')
      ..write('$_end\r\n');
    return (
      require:
          'require [${requires.map(SieveString.quote).join(', ')}]; '
          '$_mark\r\n',
      rule: out.toString(),
    );
  }

  /// [script] with the reply put in (replacing an earlier one), or taken
  /// out when [reply] is null. The rest of the script is kept as it is.
  static String apply(
    String script,
    VacationReply? reply, {
    List<String> addresses = const [],
    Duration zone = Duration.zero,
  }) {
    final rest = strip(script);
    if (reply == null) return rest;
    final p = _pieces(reply, addresses: addresses, zone: zone);
    return _insert(rest, p.require, p.rule);
  }

  /// [into] with the reply [from] has (as it is), replacing its own; [into]
  /// unchanged when [from] has none. Keeps the reply when a script is
  /// rewritten.
  static String carry({required String from, required String into}) {
    final require = _requireLine.firstMatch(from)?.group(0);
    final rule = _rule.firstMatch(from)?.group(0);
    if (require == null || rule == null) return into;
    return _insert(strip(into), require, rule);
  }

  /// [script] without the reply.
  static String strip(String script) =>
      script.replaceAll(_requireLine, '').replaceAll(_rule, '');

  static final _requireLine = RegExp(
    '^require [^\n]*; ${RegExp.escape(_mark)}\r?\n',
    multiLine: true,
  );

  static final _rule = RegExp(
    '^${RegExp.escape(_begin)}\r?\n.*?^${RegExp.escape(_end)}\r?\n?',
    multiLine: true,
    dotAll: true,
  );

  static String _insert(String rest, String require, String rule) {
    final at = _afterRequires(rest);
    return '$require${rest.substring(0, at)}$rule${rest.substring(at)}';
  }

  /// The reply in [script], or null when it has none.
  static VacationReply? parse(String script) {
    final begin = script.indexOf(_begin);
    if (begin < 0) return null;
    final end = script.indexOf(_end, begin);
    if (end < 0) return null;
    final rule = script.substring(begin + _begin.length, end);
    final head = RegExp(r'^\s*if\s+(\w+)').firstMatch(rule);
    final command = rule.indexOf(RegExp(r'\bvacation\b'));
    if (head == null || command < 0) return null;

    String? subject;
    String? message;
    String? tag;
    var i = command + 'vacation'.length;
    while (i < rule.length && rule[i] != ';') {
      final c = rule[i];
      if (c == '"') {
        final (value, next) = SieveString.read(rule, i);
        if (tag == ':subject') {
          subject = value;
        } else if (tag == null) {
          message = value;
        }
        tag = null;
        i = next;
      } else if (c == ':') {
        final word = RegExp(r':\w+').matchAsPrefix(rule, i)!.group(0)!;
        tag = word;
        i += word.length;
      } else if (c == '[') {
        i = _skipList(rule, i);
        tag = null;
      } else if (RegExp(r'\d').hasMatch(c)) {
        i = RegExp(r'\d+').matchAsPrefix(rule, i)!.end;
        tag = null;
      } else {
        i++;
      }
    }
    if (message == null) return null;
    return VacationReply(
      on: head.group(1) != 'false',
      subject: subject ?? '',
      message: message,
      start: _date(rule, 'ge'),
      end: _date(rule, 'le'),
    );
  }

  static String _dateTest(String relation, DateTime day, Duration zone) =>
      'currentdate :zone "${_zone(zone)}" :value "$relation" "date" '
      '"${_ymd(day)}"';

  static DateTime? _date(String rule, String relation) {
    final m = RegExp(':value "$relation" "date" "(\\d{4})-(\\d{2})-(\\d{2})"')
        .firstMatch(rule);
    if (m == null) return null;
    return DateTime(
      int.parse(m.group(1)!),
      int.parse(m.group(2)!),
      int.parse(m.group(3)!),
    );
  }

  static String _ymd(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  /// "+0800", "-0330".
  static String _zone(Duration offset) {
    final minutes = offset.inMinutes.abs();
    final sign = offset.isNegative ? '-' : '+';
    return '$sign${(minutes ~/ 60).toString().padLeft(2, '0')}'
        '${(minutes % 60).toString().padLeft(2, '0')}';
  }

  /// Where the script's leading `require`s (and comments) end.
  static int _afterRequires(String script) {
    var i = 0;
    var after = 0;
    while (i < script.length) {
      final c = script[i];
      if (c == ' ' || c == '\t' || c == '\r' || c == '\n') {
        i++;
      } else if (c == '#') {
        final eol = script.indexOf('\n', i);
        i = eol < 0 ? script.length : eol + 1;
        after = i;
      } else if (script.startsWith('/*', i)) {
        final close = script.indexOf('*/', i + 2);
        i = close < 0 ? script.length : close + 2;
      } else if (RegExp(r'require\b').matchAsPrefix(script, i) != null) {
        i = _statementEnd(script, i + 'require'.length);
        // The rest of that line (a comment) stays with it.
        final eol = script.indexOf('\n', i);
        if (eol >= 0 && script.substring(i, eol).trim().startsWith('#')) {
          i = eol + 1;
        } else if (eol >= 0 && script.substring(i, eol).trim().isEmpty) {
          i = eol + 1;
        }
        after = i;
      } else {
        break;
      }
    }
    return after;
  }

  /// Just past the `;` ending a statement, skipping strings.
  static int _statementEnd(String script, int i) {
    while (i < script.length) {
      final c = script[i];
      if (c == '"') {
        i = SieveString.read(script, i).$2;
      } else if (c == ';') {
        return i + 1;
      } else {
        i++;
      }
    }
    return i;
  }

  static int _skipList(String text, int i) {
    i++;
    while (i < text.length && text[i] != ']') {
      i = text[i] == '"' ? SieveString.read(text, i).$2 : i + 1;
    }
    return i + 1;
  }
}

/// Sieve quoted strings (RFC 5228 2.4.2).
abstract final class SieveString {
  /// [value] quoted: backslash and quote escaped. One line unless
  /// [multiline]: then line breaks are kept (as CRLF); other control
  /// characters become spaces either way, so a value can never end the
  /// string early.
  static String quote(String value, {bool multiline = false}) {
    final lines = multiline
        ? value.replaceAll('\r\n', '\n').replaceAll('\r', '\n')
        : value;
    final clean = lines.replaceAll(
      multiline
          ? RegExp(r'[\x00-\x08\x0B-\x1F\x7F]')
          : RegExp(r'[\x00-\x1F\x7F]'),
      ' ',
    );
    final escaped = clean.replaceAll(r'\', r'\\').replaceAll('"', r'\"');
    return '"${multiline ? escaped.replaceAll('\n', '\r\n') : escaped}"';
  }

  /// The string starting with the quote at [start], unescaped (line
  /// breaks as \n), and the index just past its closing quote.
  static (String, int) read(String text, int start) {
    final out = StringBuffer();
    var i = start + 1;
    while (i < text.length) {
      final c = text[i];
      if (c == r'\' && i + 1 < text.length) {
        out.write(text[i + 1]);
        i += 2;
      } else if (c == '"') {
        return (out.toString().replaceAll('\r\n', '\n'), i + 1);
      } else {
        out.write(c);
        i++;
      }
    }
    throw const FormatException('unterminated Sieve string');
  }
}
