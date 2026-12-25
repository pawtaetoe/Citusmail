// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'address.dart';
import 'content_type.dart';
import 'encoded_word.dart';
import 'header.dart';
import 'mail_date.dart';
import 'message_id.dart';
import 'mime_defect.dart';
import 'mime_part.dart';

/// A parsed message: the MIME tree plus convenient, decoded header values.
///
/// Header values are parsed on first access and cached. Parsing never
/// throws; invalid values come back as null or empty lists, with details in
/// [fieldDefects].
final class MimeMessage {
  MimeMessage(this.root, List<MimeDefect> structureDefects)
    : structureDefects = List.unmodifiable(structureDefects);

  final MimePart root;

  /// Defects found while splitting the message into parts.
  final List<MimeDefect> structureDefects;

  final List<MimeDefect> _fieldDefects = [];

  HeaderSection get headers => root.headers;

  /// Defects found while decoding header values that have been accessed.
  List<MimeDefect> get fieldDefects => List.unmodifiable(_fieldDefects);

  static const _addressParser = AddressParser();
  static const _encodedWords = EncodedWordDecoder();
  static const _messageIds = MessageIds();
  static const _dates = MailDateParser();

  /// Decoded Subject, or null if there is none.
  late final String? subject = _decoded('subject');

  late final List<MailAddress> from = _addresses('from');
  late final List<MailAddress> sender = _addresses('sender');
  late final List<MailAddress> replyTo = _addresses('reply-to');
  late final List<MailAddress> to = _addresses('to');
  late final List<MailAddress> cc = _addresses('cc');
  late final List<MailAddress> bcc = _addresses('bcc');

  /// The Date header, or null if missing or unreadable.
  late final MailDate? date = () {
    final value = headers.value('date');
    if (value == null) return null;
    final parsed = _dates.parse(value);
    if (parsed == null) {
      _fieldDefects.add(const MimeDefect(MimeDefectKind.invalidDate));
    }
    return parsed;
  }();

  /// Message-ID without brackets.
  late final String? messageId = () {
    final value = headers.value('message-id');
    return value == null ? null : _messageIds.parseSingle(value);
  }();

  late final List<String> inReplyTo = _ids('in-reply-to');
  late final List<String> references = _ids('references');

  /// The first text/plain body that is not an attachment.
  late final MimePart? textBody = _firstBody('text/plain');

  /// The first text/html body that is not an attachment.
  late final MimePart? htmlBody = _firstBody('text/html');

  /// The parts that make up the text to read, in order: every text part
  /// that is not a file (a photo or an attachment may come between two,
  /// and a mailing list adds its footer as one), of alternatives the HTML
  /// one, and images without a name between them.
  late final List<MimePart> bodyParts = _body('text/html');

  /// The plain-text version of the whole body, or null when a part of it
  /// is only there as HTML.
  late final String? plainText = () {
    final texts = _body('text/plain').where((p) => p.contentType.isText);
    if (texts.isEmpty ||
        texts.any((p) => p.contentType.mimeType != 'text/plain')) {
      return null;
    }
    final out = StringBuffer();
    for (final (i, part) in texts.indexed) {
      final text = part.decodeText().text;
      if (text.isEmpty) continue;
      out.write(text);
      if (i < texts.length - 1 && !text.endsWith('\n')) out.write('\n');
    }
    return out.toString();
  }();

  /// Leaf parts meant to be saved as files.
  late final List<MimePart> attachments = root.allParts
      .where((p) => p.children.isEmpty && p.isAttachment)
      .toList(growable: false);

  /// Every defect: structure plus header fields accessed so far.
  List<MimeDefect> get allDefects => [...structureDefects, ..._fieldDefects];

  String? _decoded(String name) {
    final value = headers.value(name);
    if (value == null) return null;
    final result = _encodedWords.decode(value);
    _fieldDefects.addAll(result.defects);
    return result.text;
  }

  List<MailAddress> _addresses(String name) {
    final result = <MailAddress>[];
    for (final field in headers.all(name)) {
      final parsed = _addressParser.parse(field.value);
      _fieldDefects.addAll(parsed.defects);
      result.addAll(parsed.mailboxes);
    }
    return List.unmodifiable(result);
  }

  List<String> _ids(String name) {
    final value = headers.value(name);
    return value == null
        ? const []
        : List.unmodifiable(_messageIds.parseList(value));
  }

  /// [bodyParts], with the [preferred] type of alternatives.
  List<MimePart> _body(String preferred) => List.unmodifiable(
    _bodyOf(root, preferred, inRelated: false, afterText: false),
  );

  static List<MimePart> _bodyOf(
    MimePart part,
    String preferred, {
    required bool inRelated,
    required bool afterText,
  }) {
    final type = part.contentType;
    if (part.isMultipart) {
      final related = type.subtype == 'related';
      if (type.subtype != 'alternative') {
        final parts = <MimePart>[];
        for (final child in part.children) {
          parts.addAll(
            _bodyOf(
              child,
              preferred,
              inRelated: related,
              afterText: afterText || parts.any((p) => p.contentType.isText),
            ),
          );
        }
        return parts;
      }
      final children = [
        for (final child in part.children)
          _bodyOf(child, preferred, inRelated: false, afterText: false),
      ];
      bool has(List<MimePart> parts, bool Function(ContentType type) test) =>
          parts.any((p) => test(p.contentType));
      return children
              .where((c) => has(c, (t) => t.mimeType == preferred))
              .firstOrNull ??
          children.where((c) => has(c, (t) => t.isText)).firstOrNull ??
          children.where((c) => c.isNotEmpty).firstOrNull ??
          const [];
    }
    if (part.children.isNotEmpty ||
        part.embeddedMessage != null ||
        part.isAttachment ||
        // Text with a file name is a file only after other text.
        part.filename != null && (afterText || !type.isText)) {
      return const [];
    }
    final shown = switch (type.mimeType) {
      'text/plain' || 'text/html' => true,
      // One in a multipart/related is there for the HTML to show, or not.
      final other => other.startsWith('image/') && !inRelated,
    };
    return shown ? [part] : const [];
  }

  MimePart? _firstBody(String mimeType) {
    for (final part in root.allParts) {
      if (part.children.isEmpty &&
          part.contentType.mimeType == mimeType &&
          !part.isAttachment) {
        return part;
      }
    }
    return null;
  }
}
