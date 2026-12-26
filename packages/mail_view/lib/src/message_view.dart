// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:typed_data';

import 'package:mail_protocol/mail_protocol.dart';

import 'attachment_files.dart';
import 'calendar/calendar_invite.dart';
import 'document.dart';
import 'html_converter.dart';
import 'plain_text_converter.dart';
import 'text_parts.dart';

/// A downloaded message, ready to show: its body as a safe document and
/// its attachments with safe names.
final class MessageView {
  MessageView._(
    this.message,
    this.body,
    this.isHtml,
    this.attachments,
    this.invite,
    this.shownImages,
    this.structureFiles,
  );

  /// Parses [raw] (the full message). Never throws on malformed mail.
  factory MessageView.parse(
    Uint8List raw, {
    HtmlConverter html = const HtmlConverter(),
    PlainTextConverter text = const PlainTextConverter(),
  }) {
    final message = const MimeParser().parse(raw);
    final images = _ContentIdImages(message);
    final parts = message.bodyParts;
    final texts = {
      for (final part in parts)
        if (part.contentType.mimeType == 'text/html')
          part: html.convert(
            part.decodeText().text,
            resolveContentId: images.resolve,
          )
        else if (part.contentType.isText)
          part: text.convert(
            part.decodeText().text,
            flowed:
                part.contentType.parameters['format']?.toLowerCase() ==
                'flowed',
            delSp: part.contentType.parameters['delsp']?.toLowerCase() == 'yes',
          ),
    };
    // Images between the texts, once it is known which the HTML shows.
    final between = {
      for (final part in parts)
        if (!texts.containsKey(part) && !images.used.contains(part))
          part: ?html.imageDocument((
            bytes: part.decodeBody().bytes,
            mimeType: part.contentType.mimeType,
          )),
    };
    final body = RichDocument.joined([
      for (final part in parts) ?texts[part] ?? between[part],
    ]);

    // A named part meant to show inline, that the text does not show (a
    // photo Apple Mail puts after the text), is listed too: else it could
    // be neither seen nor saved. So is an image between the texts that
    // can't be shown there.
    bool unshownInline(MimePart part) =>
        part.embeddedMessage == null &&
        !texts.containsKey(part) &&
        !between.containsKey(part) &&
        ((part.disposition?.isInline ?? false) && part.filename != null ||
            parts.contains(part));
    final attachments = [
      for (final part in message.root.allParts)
        if (part.children.isEmpty &&
            (part.isAttachment || unshownInline(part)) &&
            !images.used.contains(part))
          AttachmentView._(part)
        else if (part.embeddedMessage != null)
          AttachmentView._(part, forwarded: part.embeddedMessage),
    ];
    return MessageView._(
      message,
      body,
      texts.keys.any((p) => p.contentType.mimeType == 'text/html'),
      List.unmodifiable(attachments),
      _invite(message),
      List.unmodifiable([
        for (final part in message.root.allParts)
          if (images.used.contains(part) || between.containsKey(part))
            AttachmentView._(part),
      ]),
      List.unmodifiable(message.attachments.map(AttachmentView._)),
    );
  }

  /// An email whose text alone was downloaded ("Available offline"):
  /// [header] (its header section), [root] (its BODYSTRUCTURE) and its
  /// text parts by section ([TextParts.wanted]). It reads like [parse]
  /// of the whole message, without the files, which are not there.
  factory MessageView.fromParts(
    Uint8List header,
    ImapBodyPart root,
    Map<String, Uint8List> parts,
  ) => MessageView.parse(TextParts.assemble(header, root, parts));

  /// The calendar event the message carries (an invitation, a
  /// cancellation or an answer), from its text/calendar part, else an
  /// attached .ics file.
  static CalendarInvite? _invite(MimeMessage message) {
    MimePart? best;
    for (final part in message.root.allParts) {
      if (part.children.isNotEmpty || part.rawSize > maxCalendarSize) {
        continue;
      }
      final type = part.contentType.mimeType;
      final name = part.filename?.toLowerCase() ?? '';
      final calendar =
          type == 'text/calendar' ||
          type == 'application/ics' ||
          name.endsWith('.ics');
      if (!calendar) continue;
      // The part that says what it is for wins (Outlook adds the same
      // event again as an attachment).
      if (best == null ||
          (best.contentType.parameters['method'] == null &&
              part.contentType.parameters['method'] != null)) {
        best = part;
      }
    }
    if (best == null) return null;
    return CalendarInvite.parse(
      best.decodeText().text,
      methodHint: best.contentType.parameters['method'],
    );
  }

  /// Larger calendar parts are not read (exports, not invitations).
  static const maxCalendarSize = 3 * 1024 * 1024;

  final MimeMessage message;
  final RichDocument body;

  /// Whether [body] came from the HTML version, or a part of it did.
  final bool isHtml;
  final List<AttachmentView> attachments;

  /// The images the text shows (by `cid:` links, or between two texts),
  /// which [attachments] leaves out.
  final List<AttachmentView> shownImages;

  /// The files as the server's BODYSTRUCTURE lists them, in order: also
  /// images the text shows, but none sent inline.
  final List<AttachmentView> structureFiles;

  /// The calendar event in the message, if it has one.
  final CalendarInvite? invite;

  /// Text for the search index: the body text, capped.
  String get searchableText {
    final text = body.plainText;
    return text.length > maxSearchableLength
        ? text.substring(0, maxSearchableLength)
        : text;
  }

  static const maxSearchableLength = 200000;
}

/// One attachment. The name is the sender's and untrusted: use [fileName]
/// for saving and [displayName] for showing.
final class AttachmentView {
  AttachmentView._(this._part, {MimeMessage? forwarded})
    : fileName = FilePart.safeName(
        forwarded == null
            ? _part.filename
            : '${forwarded.subject?.trim().isNotEmpty == true ? forwarded.subject : 'message'}.eml',
        _part.contentType.mimeType,
      ),
      mimeType = forwarded == null
          ? _part.contentType.mimeType
          : 'message/rfc822';

  final MimePart _part;

  /// A name safe to save under (no paths, no hidden direction changes).
  final String fileName;
  final String mimeType;

  /// Shown to the user; the same sanitised name.
  String get displayName => fileName;

  /// Content-Disposition: inline (meant to be shown inside the text).
  bool get inline => _part.disposition?.isInline ?? false;

  /// The Content-ID a `cid:` link in the text could show it by.
  String? get contentId => _part.contentId;

  /// Approximate decoded size, without decoding.
  int get approximateSize => switch (_part.transferEncoding) {
    TransferEncoding.base64 => _part.rawSize * 3 ~/ 4,
    _ => _part.rawSize,
  };

  /// The decoded content (for a forwarded message, the message itself).
  Uint8List bytes() => _part.decodeBody().bytes;
}

/// Image parts by Content-ID, remembering which the HTML used so they are
/// not listed again as attachments.
final class _ContentIdImages {
  _ContentIdImages(MimeMessage message) {
    for (final part in message.root.allParts) {
      final id = part.contentId;
      if (id != null &&
          part.children.isEmpty &&
          part.contentType.mimeType.startsWith('image/')) {
        _byId.putIfAbsent(id, () => part);
      }
    }
  }

  final _byId = <String, MimePart>{};
  final _decoded = <MimePart, ContentIdImage>{};

  Iterable<MimePart> get used => _decoded.keys;

  /// The image, decoded once however often the HTML shows it.
  ContentIdImage? resolve(String contentId) {
    final part = _byId[contentId];
    if (part == null) return null;
    return _decoded[part] ??= (
      bytes: part.decodeBody().bytes,
      mimeType: part.contentType.mimeType,
    );
  }
}
