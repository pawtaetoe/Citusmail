// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:math';

import 'package:mail_protocol/mail_protocol.dart' show cutText;

import 'document.dart';

/// Converts a plain-text body into a [RichDocument]: paragraphs, `>`
/// quotes as quote blocks, and web and mail addresses as links. Each
/// paragraph runs the way its first letter does (Hebrew or Arabic right
/// to left).
final class PlainTextConverter {
  const PlainTextConverter({this.maxLength = 2000000});

  /// Longer text is cut (and the document marked truncated).
  final int maxLength;

  /// Quotes nested deeper than this are shown at this depth.
  static const maxDepth = 50;

  /// [flowed] and [delSp] follow the `format=flowed` and `delsp=yes`
  /// Content-Type parameters (RFC 3676).
  RichDocument convert(String text, {bool flowed = false, bool delSp = false}) {
    final truncated = text.length > maxLength;
    final body = (truncated ? cutText(text, maxLength) : text)
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n');
    final lines = _QuotedLine.split(body);
    final joined = flowed ? _unflow(lines, delSp: delSp) : lines;
    return RichDocument(_blocks(joined), truncated: truncated);
  }

  /// Joins soft-broken lines: in format=flowed a line ending in a space
  /// continues on the next line of the same quote depth.
  static List<_QuotedLine> _unflow(
    List<_QuotedLine> lines, {
    required bool delSp,
  }) {
    final result = <_QuotedLine>[];
    final joined = StringBuffer();
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      // Space-stuffing: the sender added one leading space (for quoted
      // lines it was already removed with the quote marks).
      final text = line.depth == 0 && line.text.startsWith(' ')
          ? line.text.substring(1)
          : line.text;
      final signature = joined.isEmpty && text == '-- ';
      if (text.endsWith(' ') &&
          !signature &&
          i + 1 < lines.length &&
          lines[i + 1].depth == line.depth) {
        joined.write(delSp ? text.substring(0, text.length - 1) : text);
        continue;
      }
      joined.write(text);
      result.add(_QuotedLine(line.depth, joined.toString()));
      joined.clear();
    }
    return result;
  }

  /// Lines become paragraphs, and runs of quoted ones quotes, down to
  /// [maxDepth]. Without recursion: the depth is the sender's choice.
  static List<Block> _blocks(List<_QuotedLine> lines) {
    // The blocks at each depth, from the text down to the current quote.
    final open = <List<Block>>[[]];
    final paragraph = <String>[];

    void endParagraph() {
      if (paragraph.isEmpty) return;
      final inlines = <Inline>[];
      for (var i = 0; i < paragraph.length; i++) {
        if (i > 0) inlines.add(const LineBreak());
        inlines.addAll(_linkify(paragraph[i]));
      }
      open.last.add(
        ParagraphBlock(
          List.unmodifiable(inlines),
          direction: Inline.directionOf(inlines),
        ),
      );
      paragraph.clear();
    }

    void moveTo(int depth) {
      if (depth == open.length - 1) return;
      endParagraph();
      while (open.length - 1 < depth) {
        open.add([]);
      }
      while (open.length - 1 > depth) {
        final inner = open.removeLast();
        if (inner.isEmpty) continue;
        open.last.add(
          QuoteBlock(
            List.unmodifiable(inner),
            direction: Block.firstDirection(inner),
          ),
        );
      }
    }

    for (final line in lines) {
      moveTo(line.depth);
      if (line.text.trim().isEmpty) {
        endParagraph();
      } else {
        paragraph.add(line.text.trimRight());
      }
    }
    moveTo(0);
    endParagraph();
    return open.single;
  }

  /// Splits text into runs, turning web and mail addresses into links.
  static List<Inline> _linkify(String text) {
    final runs = <Inline>[];
    var position = 0;
    for (final match in _links.allMatches(text)) {
      // Trailing punctuation usually ends the sentence, not the link.
      var end = match.end;
      while (end > match.start && '.,;:!?\'")]>'.contains(text[end - 1])) {
        end--;
      }
      final candidate = text.substring(match.start, end);
      final href = candidate.toLowerCase().startsWith('www.')
          ? 'https://$candidate'
          : candidate.contains('@') &&
                !candidate.contains('://') &&
                !candidate.toLowerCase().startsWith('mailto:')
          ? 'mailto:$candidate'
          : candidate;
      final link = SafeLinks.parse(href);
      if (link == null) continue;
      if (match.start > position) {
        runs.add(TextRun(text.substring(position, match.start)));
      }
      runs.add(TextRun(candidate, link: link));
      position = end;
    }
    if (position < text.length) runs.add(TextRun(text.substring(position)));
    return runs;
  }

  /// An address starts where a word does, so a long word without an "@"
  /// is read once, not again from each of its letters.
  static final _links = RegExp(
    r'''(?:https?://|mailto:|www\.)[^\s<>"]+|(?<![A-Za-z0-9._%+-])[A-Za-z0-9._%+-]{1,256}@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+''',
    caseSensitive: false,
  );
}

/// A line with its quote depth (number of leading `>`, at most
/// [PlainTextConverter.maxDepth]).
final class _QuotedLine {
  const _QuotedLine(this.depth, this.text);

  final int depth;
  final String text;

  static List<_QuotedLine> split(String body) => [
    for (final line in body.split('\n')) _parse(line),
  ];

  static _QuotedLine _parse(String line) {
    var depth = 0;
    var i = 0;
    while (i < line.length && line[i] == '>') {
      depth++;
      i++;
      // "> > text" is also depth 2.
      if (i + 1 < line.length && line[i] == ' ' && line[i + 1] == '>') i++;
    }
    var text = line.substring(i);
    if (depth > 0 && text.startsWith(' ')) text = text.substring(1);
    return _QuotedLine(min(depth, PlainTextConverter.maxDepth), text);
  }
}
