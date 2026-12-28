// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:typed_data';

import 'writing_direction.dart';

/// A message body reduced to what is safe to show: text with simple
/// structure, links, and images that are already inside the message.
///
/// The only remote resources it can name are content images
/// ([RemoteImageInline]), as addresses. A renderer shows them only when
/// the app hands it bytes, which it fetches only after the user asks
/// (through `mail_web`). Tracking pixels are not in the document at all.
final class RichDocument {
  const RichDocument(
    this.blocks, {
    this.remoteImages = 0,
    this.trackers = 0,
    this.trackerHosts = const {},
    this.truncated = false,
  });

  static const empty = RichDocument([]);

  /// [documents] one after the other.
  factory RichDocument.joined(List<RichDocument> documents) =>
      switch (documents) {
        [] => empty,
        [final only] => only,
        _ => RichDocument(
          List.unmodifiable([for (final d in documents) ...d.blocks]),
          remoteImages: documents.fold(0, (sum, d) => sum + d.remoteImages),
          trackers: documents.fold(0, (sum, d) => sum + d.trackers),
          trackerHosts: Set.unmodifiable({
            for (final d in documents) ...d.trackerHosts,
          }),
          truncated: documents.any((d) => d.truncated),
        ),
      };

  final List<Block> blocks;

  /// Content images on the sender's servers (not loaded by default).
  final int remoteImages;

  /// Tracking pixels found and left out for good.
  final int trackers;

  /// Where those trackers would have reported to (at most a few hosts).
  final Set<String> trackerHosts;

  /// Parts were left out because the message was too large or too deeply
  /// nested to show safely.
  final bool truncated;

  /// Paragraphs, headings, preformatted text and rules, in reading order,
  /// from however deep. Quoted ones are left out when [quotes] is false.
  Iterable<Block> leafBlocks({bool quotes = true}) => _leaves(blocks, quotes);

  static Iterable<Block> _leaves(List<Block> blocks, bool quotes) sync* {
    for (final block in blocks) {
      switch (block) {
        case ParagraphBlock() ||
            HeadingBlock() ||
            PreformattedBlock() ||
            RuleBlock():
          yield block;
        case QuoteBlock(:final children):
          if (quotes) yield* _leaves(children, quotes);
        case ListBlock(:final items):
          for (final item in items) {
            yield* _leaves(item, quotes);
          }
        case TableBlock(:final rows):
          for (final row in rows) {
            for (final cell in row) {
              yield* _leaves(cell.blocks, quotes);
            }
          }
      }
    }
  }

  /// The last block when it is surely the message being answered: a quote
  /// at the very end, under a line such as "On 3 November, Maya wrote:",
  /// with the sender's own words before it. Null when unsure, as with
  /// answers between quotes, a forwarded message, or nothing but a quote.
  QuoteBlock? get repeatedQuote {
    if (blocks.length < 3) return null;
    if (blocks.last case final QuoteBlock quote) {
      final attribution = blocks[blocks.length - 2];
      if (attribution is! ParagraphBlock ||
          !_attribution.hasMatch(_textOf([attribution]).trim())) {
        return null;
      }
      final own = _leaves(blocks.sublist(0, blocks.length - 2), false);
      return _textOf(own).trim().isEmpty ? null : quote;
    }
    return null;
  }

  /// A date or an address, then a colon at the end: enough in most
  /// languages, and not "Begin forwarded message:".
  static final _attribution = RegExp(r'[\d@][^]*[:：]$');

  /// The text of the document, for search and previews.
  String get plainText => _textOf(leafBlocks());

  static String _textOf(Iterable<Block> leaves) {
    final out = StringBuffer();
    for (final block in leaves) {
      switch (block) {
        case ParagraphBlock(:final inlines) || HeadingBlock(:final inlines):
          for (final inline in inlines) {
            switch (inline) {
              case TextRun(:final text):
                out.write(text);
              case LineBreak():
                out.write('\n');
              case ImageInline(:final alt) || RemoteImageInline(:final alt):
                if (alt.isNotEmpty) out.write(alt);
            }
          }
          out.write('\n');
        case PreformattedBlock(:final text):
          out
            ..write(text)
            ..write('\n');
        case RuleBlock() || QuoteBlock() || ListBlock() || TableBlock():
          break;
      }
    }
    return out.toString();
  }
}

/// A block-level piece of the document.
sealed class Block {
  const Block();

  /// Which way it runs: from the sender's `dir`, else from its first
  /// letter. Null: the app's direction.
  WritingDirection? get direction => null;

  /// The direction of the first of [blocks] that has one.
  static WritingDirection? firstDirection(List<Block> blocks) {
    for (final block in blocks) {
      if (block.direction case final direction?) return direction;
    }
    return null;
  }
}

final class ParagraphBlock extends Block {
  const ParagraphBlock(this.inlines, {this.direction});

  final List<Inline> inlines;

  @override
  final WritingDirection? direction;
}

final class HeadingBlock extends Block {
  const HeadingBlock(this.level, this.inlines, {this.direction});

  /// 1 to 6.
  final int level;
  final List<Inline> inlines;

  @override
  final WritingDirection? direction;
}

/// Quoted text (`<blockquote>`, or `>` lines in plain text).
final class QuoteBlock extends Block {
  const QuoteBlock(this.children, {this.direction});

  final List<Block> children;

  /// Which side its bar is on.
  @override
  final WritingDirection? direction;
}

final class ListBlock extends Block {
  const ListBlock({required this.ordered, required this.items, this.direction});

  final bool ordered;

  /// Each item is a list of blocks.
  final List<List<Block>> items;

  /// Which side its markers are on.
  @override
  final WritingDirection? direction;
}

/// Text shown exactly as written, in a fixed-width font.
final class PreformattedBlock extends Block {
  const PreformattedBlock(this.text);

  final String text;
}

/// A horizontal line.
final class RuleBlock extends Block {
  const RuleBlock();
}

/// A data table (one with header cells). Layout tables are flattened
/// into ordinary blocks instead, which reads better on narrow screens.
final class TableBlock extends Block {
  const TableBlock(this.rows);

  final List<List<TableCell>> rows;
}

final class TableCell {
  const TableCell(this.blocks, {this.header = false});

  final List<Block> blocks;
  final bool header;
}

/// Inline content of a paragraph or heading.
sealed class Inline {
  const Inline();

  /// The direction of [inlines] by their first letter.
  static WritingDirection? directionOf(List<Inline> inlines) {
    for (final inline in inlines) {
      if (inline is TextRun) {
        if (WritingDirection.firstStrong(inline.text) case final found?) {
          return found;
        }
      }
    }
    return null;
  }
}

/// Text with a style and, optionally, a link.
final class TextRun extends Inline {
  const TextRun(this.text, {this.style = TextStyleFlags.none, this.link});

  final String text;
  final TextStyleFlags style;

  /// Only `http`, `https` and `mailto` links are kept.
  final Uri? link;
}

final class LineBreak extends Inline {
  const LineBreak();
}

/// An image that is part of the message itself (a `cid:` attachment or a
/// `data:` URI). Remote images never become one of these.
final class ImageInline extends Inline {
  const ImageInline(
    this.bytes, {
    required this.mimeType,
    this.alt = '',
    this.width,
    this.height,
    this.link,
  });

  final Uint8List bytes;

  /// `image/png`, `image/jpeg`, `image/gif` or `image/webp`.
  final String mimeType;
  final String alt;

  /// Size hints from the HTML, in logical pixels.
  final double? width;
  final double? height;
  final Uri? link;
}

/// A content image on the sender's server. Not loaded unless the user
/// asks: until then, a renderer shows only [alt]. Tracking pixels never
/// become one of these.
final class RemoteImageInline extends Inline {
  const RemoteImageInline(
    this.url, {
    this.alt = '',
    this.width,
    this.height,
    this.link,
  });

  /// `https:` (an `http:` or `//` address is upgraded to https).
  final Uri url;
  final String alt;

  /// Size hints from the HTML, in logical pixels.
  final double? width;
  final double? height;
  final Uri? link;
}

/// Text styles as flags.
final class TextStyleFlags {
  const TextStyleFlags({
    this.bold = false,
    this.italic = false,
    this.underline = false,
    this.strike = false,
    this.code = false,
  });

  static const none = TextStyleFlags();

  final bool bold;
  final bool italic;
  final bool underline;
  final bool strike;
  final bool code;

  TextStyleFlags copyWith({
    bool? bold,
    bool? italic,
    bool? underline,
    bool? strike,
    bool? code,
  }) => TextStyleFlags(
    bold: bold ?? this.bold,
    italic: italic ?? this.italic,
    underline: underline ?? this.underline,
    strike: strike ?? this.strike,
    code: code ?? this.code,
  );

  @override
  bool operator ==(Object other) =>
      other is TextStyleFlags &&
      other.bold == bold &&
      other.italic == italic &&
      other.underline == underline &&
      other.strike == strike &&
      other.code == code;

  @override
  int get hashCode => Object.hash(bold, italic, underline, strike, code);
}

/// Which links may be shown as links. Everything else (`javascript:`,
/// `file:`, `data:`, app schemes...) becomes plain text.
abstract final class SafeLinks {
  static const schemes = {'http', 'https', 'mailto'};

  static Uri? parse(String? href) {
    if (href == null) return null;
    final trimmed = href.trim();
    if (trimmed.isEmpty || trimmed.length > 4096) return null;
    final uri = Uri.tryParse(trimmed);
    if (uri == null || !schemes.contains(uri.scheme.toLowerCase())) {
      return null;
    }
    if (uri.scheme.toLowerCase() != 'mailto' && uri.host.isEmpty) return null;
    return uri;
  }
}
