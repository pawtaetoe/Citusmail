// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:mail_view/mail_view.dart';
import 'package:test/test.dart';

// Invented sample text: Hebrew "hello world", Arabic "good morning".
const hebrew = 'שלום עולם';
const arabic = 'صباح الخير';

List<Block> html(String source) => const HtmlConverter().convert(source).blocks;

List<Block> plain(String source) =>
    const PlainTextConverter().convert(source).blocks;

void main() {
  group('first strong letter', () {
    test('Hebrew and Arabic run right to left', () {
      expect(WritingDirection.firstStrong(hebrew), WritingDirection.rtl);
      expect(WritingDirection.firstStrong(arabic), WritingDirection.rtl);
    });

    test('digits and punctuation are skipped', () {
      expect(WritingDirection.firstStrong('12. $hebrew'), WritingDirection.rtl);
      expect(WritingDirection.firstStrong('(3) Hello'), WritingDirection.ltr);
      expect(WritingDirection.firstStrong('12:30 !'), isNull);
    });

    test('the first letter wins in mixed text', () {
      expect(WritingDirection.firstStrong('PDF $hebrew'), WritingDirection.ltr);
      expect(WritingDirection.firstStrong('$arabic PDF'), WritingDirection.rtl);
    });
  });

  group('HTML', () {
    test('dir="rtl" on a paragraph', () {
      final blocks = html('<p dir="rtl">Hello</p><p>Hello</p>');
      expect(blocks.map((b) => b.direction), [
        WritingDirection.rtl,
        WritingDirection.ltr,
      ]);
    });

    test('dir is inherited, from the html element down', () {
      final blocks = html(
        '<html dir="rtl"><body><div><p>Hello</p></div>'
        '<blockquote><p>Quoted</p></blockquote>'
        '<ul><li>One</li></ul><h2>Title</h2></body></html>',
      );
      expect(
        blocks.map((b) => b.direction),
        everyElement(WritingDirection.rtl),
      );
      final quote = blocks[1] as QuoteBlock;
      expect(quote.children.single.direction, WritingDirection.rtl);
    });

    test('dir="ltr" inside rtl, and auto detects', () {
      final blocks = html(
        '<div dir="rtl"><p dir="ltr">$hebrew</p><p dir="auto">Hello</p></div>',
      );
      expect(blocks.map((b) => b.direction), [
        WritingDirection.ltr,
        WritingDirection.ltr,
      ]);
    });

    test('without dir, the first letter decides', () {
      final blocks = html(
        '<p>$arabic</p><blockquote><p>$hebrew</p></blockquote>'
        '<h1>$hebrew</h1><p>123</p>',
      );
      expect(blocks.map((b) => b.direction), [
        WritingDirection.rtl,
        WritingDirection.rtl,
        WritingDirection.rtl,
        null,
      ]);
    });
  });

  group('plain text', () {
    test('each paragraph by its first letter', () {
      final blocks = plain('$hebrew\nmore\n\nHello $arabic\n\n$arabic');
      expect(blocks.map((b) => b.direction), [
        WritingDirection.rtl,
        WritingDirection.ltr,
        WritingDirection.rtl,
      ]);
    });

    test('quotes follow their first paragraph', () {
      final blocks = plain('> $hebrew\n\nHello');
      expect(blocks.first, isA<QuoteBlock>());
      expect(blocks.map((b) => b.direction), [
        WritingDirection.rtl,
        WritingDirection.ltr,
      ]);
    });
  });
}
