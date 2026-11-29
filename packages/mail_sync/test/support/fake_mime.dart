// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:convert';
import 'dart:typed_data';

import 'package:mail_protocol/mail_protocol.dart';

/// What the fake servers answer for an email's parts: BODYSTRUCTURE,
/// BODY.PEEK[HEADER] and parts by section (BODY.PEEK[1.2]), each as the
/// whole message has it.
abstract final class FakeMime {
  /// `BODY.PEEK[1.2]` and the like: one part by its section number.
  static final section = RegExp(r'BODY\.PEEK\[(\d+(?:\.\d+)*)\]');

  /// For the FETCH [line] of the email [raw]: its BODYSTRUCTURE item, if
  /// asked, and the literals of its header and parts asked for.
  static ({String? structure, String literals}) textItems(
    Uint8List raw,
    String line,
  ) {
    final upper = line.toUpperCase();
    final wantsStructure = upper.contains('BODYSTRUCTURE');
    final wantsHeader = upper.contains('BODY.PEEK[HEADER]');
    if (!wantsStructure && !wantsHeader && !section.hasMatch(line)) {
      return (structure: null, literals: '');
    }
    final parsed = const MimeParser().parse(raw);
    final literals = StringBuffer();
    if (wantsHeader) {
      final text = latin1.decode(raw);
      final end = text.indexOf('\r\n\r\n');
      final head = end < 0 ? '$text\r\n\r\n' : text.substring(0, end + 4);
      literals.write(' BODY[HEADER] {${head.length}}\r\n$head');
    }
    for (final match in section.allMatches(line)) {
      final number = match.group(1)!;
      final part = parsed.root.allParts
          .where((p) => p.section == number && !p.isMultipart)
          .firstOrNull;
      final bytes = part == null ? '' : latin1.decode(part.rawBody);
      literals.write(' BODY[$number] {${bytes.length}}\r\n$bytes');
    }
    return (
      structure: wantsStructure
          ? 'BODYSTRUCTURE ${structure(parsed.root)}'
          : null,
      literals: literals.toString(),
    );
  }

  /// [part] as a BODYSTRUCTURE (RFC 9051 7.5.2), with the extension data
  /// the client reads (the disposition).
  static String structure(MimePart part) {
    String q(String? s) => s == null
        ? 'NIL'
        : '"${s.replaceAll(r'\', r'\\').replaceAll('"', r'\"')}"';
    String params(MimeParameters p) => p.isEmpty
        ? 'NIL'
        : '(${[for (final MapEntry(:key, :value) in p.values.entries) '${q(key)} ${q(value)}'].join(' ')})';
    final type = part.contentType;
    if (part.isMultipart) {
      return '(${part.children.map(structure).join()} ${q(type.subtype)} '
          '${params(type.parameters)} NIL NIL NIL)';
    }
    final disposition = switch (part.disposition) {
      final d? => '(${q(d.type)} ${params(d.parameters)})',
      null => 'NIL',
    };
    final encoding =
        part.headers.value('content-transfer-encoding')?.trim() ?? '7BIT';
    final id = part.headers.value('content-id')?.trim();
    final lines = '\n'.allMatches(latin1.decode(part.rawBody)).length;
    final text = StringBuffer(
      '(${q(type.type)} ${q(type.subtype)} ${params(type.parameters)} '
      '${q(id)} NIL ${q(encoding)} ${part.rawSize}',
    );
    if (type.isEmbeddedMessage && part.embeddedMessage != null) {
      text.write(' NIL ${structure(part.embeddedMessage!.root)} $lines');
    } else if (type.isText) {
      text.write(' $lines');
    }
    text.write(' NIL $disposition NIL NIL)');
    return text.toString();
  }
}
