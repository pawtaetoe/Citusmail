// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:mail_protocol/mail_protocol.dart';

/// The text of an email without its files: what is downloaded of an
/// email nobody opened ("Available offline", reading ahead for the
/// "Found in your mail" pages, verification codes, read receipts). From
/// the server's BODYSTRUCTURE, which parts to download, and a message
/// made of the original header and those parts, in the original's shape,
/// that [MessageView.parse] reads like any other.
///
/// The parts are the text/plain and text/html ones, and two small text
/// structures the app reads: an invitation's text/calendar part, and a
/// report's message/disposition-notification (a read receipt) or
/// message/delivery-status (a bounce) part. Never an attachment, an
/// image, a forwarded message or any other file: those download only
/// when the user opens the email or the file.
///
/// Nothing in a part is decoded or changed here: each keeps its type,
/// charset and transfer encoding, so the parser reads it as it would in
/// the whole message.
abstract final class TextParts {
  /// A text part larger than this (as sent, still encoded) is left out.
  static const maxPartBytes = 2 * 1024 * 1024;

  /// A calendar part larger than this is left out (an export, not an
  /// invitation; as [MessageView.maxCalendarSize]).
  static const maxCalendarBytes = 3 * 1024 * 1024;

  /// A report's status part larger than this is left out (they are a few
  /// lines).
  static const maxReportBytes = 64 * 1024;

  /// At most this many parts are downloaded of one email.
  static const maxParts = 10;

  /// A header larger than this is not kept (the email is left out).
  static const maxHeaderBytes = 256 * 1024;

  /// The parts of [root] to download, in order: text/plain and text/html
  /// leaves that are not files ([_isText]), at most [maxBytes] each;
  /// text/calendar parts ([isCalendar]) and report status parts
  /// ([isReport]), within their own bounds; all outside any forwarded
  /// message, [maxParts] in all.
  static List<ImapBodyPart> wanted(
    ImapBodyPart root, {
    int maxBytes = maxPartBytes,
  }) {
    final parts = <ImapBodyPart>[];
    // Whether [part] has text to read, also when too large to download.
    bool visit(ImapBodyPart part, {required bool afterText}) {
      if (part.isMultipart) {
        // A forwarded message's own parts are never visited: only the
        // children of multiparts, not the bodies of message/* parts.
        final versions = part.contentType.subtype == 'alternative';
        var found = false;
        for (final child in part.children) {
          final after = !versions && (afterText || found);
          if (visit(child, afterText: after)) found = true;
        }
        return found;
      }
      final text = _isText(part, afterText: afterText);
      if (parts.length >= maxParts) return text;
      if (text && part.size <= maxBytes ||
          isCalendar(part) && part.size <= maxCalendarBytes ||
          isReport(part) && part.size <= maxReportBytes) {
        parts.add(part);
      }
      return text;
    }

    visit(root, afterText: false);
    return parts;
  }

  /// Whether [part] is text to read (text/plain or text/html, not a file).
  /// As in [MimeMessage.bodyParts], one with a file name is only when sent
  /// inline and not [afterText].
  static bool _isText(ImapBodyPart part, {required bool afterText}) {
    final type = part.contentType;
    if (type.type != 'text') return false;
    if (type.subtype != 'plain' && type.subtype != 'html') return false;
    if (part.disposition?.isAttachment ?? false) return false;
    if (part.filename?.trim().isEmpty ?? true) return true;
    return (part.disposition?.isInline ?? false) && !afterText;
  }

  /// Whether [part] is an invitation's (or an answer's) calendar: a
  /// text/calendar part, also when attached as an .ics file. Text, read
  /// as data and never run.
  static bool isCalendar(ImapBodyPart part) =>
      part.contentType.mimeType == 'text/calendar';

  /// Whether [part] is a report's status: a read receipt's
  /// message/disposition-notification or a bounce's
  /// message/delivery-status. A few lines of fields, not a message.
  static bool isReport(ImapBodyPart part) =>
      switch (part.contentType.mimeType) {
        'message/disposition-notification' || 'message/delivery-status' => true,
        _ => false,
      };

  /// A message of [header] (the original header section, as fetched) and
  /// the downloaded [parts] (by section, as fetched with BODY.PEEK), in
  /// the shape of [root]: multiparts keep their kind, only the parts in
  /// [parts] are in them, and a multipart left empty is dropped. With no
  /// text at all, an empty text/plain body.
  static Uint8List assemble(
    Uint8List header,
    ImapBodyPart root,
    Map<String, Uint8List> parts,
  ) {
    final out = BytesBuilder(copy: false);
    void line(String text) => out.add(latin1.encode('$text\r\n'));

    for (final field in _keptFields(header)) {
      out.add(field);
    }
    line('MIME-Version: 1.0');
    final random = Random.secure();
    String boundary() {
      // Random, and checked against the parts.
      while (true) {
        final candidate = [
          '=_citusmail_text_',
          for (var i = 0; i < 16; i++)
            random.nextInt(256).toRadixString(16).padLeft(2, '0'),
        ].join();
        final bytes = latin1.encode(candidate);
        if (!parts.values.any((p) => _contains(p, bytes))) return candidate;
      }
    }

    bool has(ImapBodyPart part) => part.isMultipart
        ? part.children.any(has)
        : parts.containsKey(part.section);

    void write(ImapBodyPart part) {
      if (part.isMultipart) {
        final kept = part.children.where(has).toList();
        final b = boundary();
        final report = switch (part.contentType.parameters['report-type']) {
          final type? when _token(type).isNotEmpty =>
            '; report-type="${_token(type)}"',
          _ => '',
        };
        line(
          'Content-Type: multipart/${_token(part.contentType.subtype)}; '
          'boundary="$b"$report',
        );
        line('');
        for (final child in kept) {
          line('--$b');
          write(child);
          line('');
        }
        line('--$b--');
        return;
      }
      final type = part.contentType;
      final params = [
        for (final name in const ['charset', 'format', 'delsp', 'method'])
          if (type.parameters[name] case final value?)
            if (_token(value).isNotEmpty) '; $name="${_token(value)}"',
      ].join();
      line('Content-Type: ${type.type}/${_token(type.subtype)}$params');
      if (part.encoding case final encoding?) {
        if (_token(encoding).isNotEmpty) {
          line('Content-Transfer-Encoding: ${_token(encoding)}');
        }
      }
      line('');
      final body = parts[part.section] ?? Uint8List(0);
      out.add(body);
      if (body.isNotEmpty && body.last != 0x0A) line('');
    }

    if (has(root)) {
      write(root);
    } else {
      line('Content-Type: text/plain; charset="utf-8"');
      line('');
    }
    return out.takeBytes();
  }

  /// The fields of [header] but those about the body (its type, encoding
  /// and the like), each with its folded lines, as bytes.
  static List<Uint8List> _keptFields(Uint8List header) {
    const dropped = {
      'content-type',
      'content-transfer-encoding',
      'content-disposition',
      'content-id',
      'content-description',
      'content-length',
      'mime-version',
    };
    final text = latin1.decode(header);
    final lines = text.split('\n');
    final fields = <StringBuffer>[];
    for (final raw in lines) {
      final l = raw.endsWith('\r') ? raw.substring(0, raw.length - 1) : raw;
      if (l.isEmpty) break; // the end of the header section
      if ((l.startsWith(' ') || l.startsWith('\t')) && fields.isNotEmpty) {
        fields.last.write('$l\r\n');
      } else {
        fields.add(StringBuffer('$l\r\n'));
      }
    }
    return [
      for (final field in fields)
        // A damaged line would end the headers for the parser.
        if (_fieldName.firstMatch('$field')?.group(1) case final name?
            when !dropped.contains(name.toLowerCase()))
          latin1.encode('$field'),
    ];
  }

  // A field's name and colon, as [MimeParser] accepts them.
  static final _fieldName = RegExp(r'^([!-9;-~]+)[ \t]*:');

  /// [value] with only the characters a MIME token or quoted parameter
  /// needs (letters, digits and `-_.+:`), so nothing from the server can
  /// break the structure.
  static String _token(String value) =>
      value.replaceAll(RegExp(r'[^A-Za-z0-9\-_.+:]'), '');

  static bool _contains(Uint8List haystack, List<int> needle) {
    outer:
    for (var i = 0; i + needle.length <= haystack.length; i++) {
      for (var j = 0; j < needle.length; j++) {
        if (haystack[i + j] != needle[j]) continue outer;
      }
      return true;
    }
    return false;
  }
}
