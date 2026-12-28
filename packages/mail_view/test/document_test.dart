// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:mail_view/mail_view.dart';
import 'package:test/test.dart';

void main() {
  group('the repeated message', () {
    ParagraphBlock text(String s) => ParagraphBlock([TextRun(s)]);
    final quote = QuoteBlock([text('Earlier words')]);
    final wrote = text('On 3 November, Maya wrote:');

    test('is the quote at the end, under who wrote it when', () {
      final body = RichDocument([text('Yes.'), wrote, quote]);
      expect(body.repeatedQuote, same(quote));
      expect(body.plainText, contains('Earlier words'));
    });

    for (final (why, blocks) in [
      ('no quote', [text('Yes.'), wrote]),
      ('text after the quote', [text('Yes.'), wrote, quote, text('And no.')]),
      ('no words of the sender', [wrote, quote]),
      ('only blank words before', [text(' '), wrote, quote]),
      ('no line saying who wrote it', [text('Yes.'), text('Hm'), quote]),
      (
        'a forwarded message',
        [text('See this.'), text('Begin forwarded message:'), quote],
      ),
    ]) {
      test('is not guessed: $why', () {
        expect(RichDocument(blocks).repeatedQuote, isNull);
      });
    }
  });

  test('the plain text takes every block in order, however nested', () {
    const document = RichDocument([
      HeadingBlock(1, [TextRun('Title')]),
      QuoteBlock([
        ListBlock(
          ordered: false,
          items: [
            [
              ParagraphBlock([TextRun('one'), LineBreak(), TextRun('two')]),
            ],
            [PreformattedBlock('code')],
          ],
        ),
      ]),
      RuleBlock(),
      TableBlock([
        [
          TableCell([
            ParagraphBlock([TextRun('left')]),
          ]),
          TableCell([
            ParagraphBlock([TextRun('right')]),
          ]),
        ],
      ]),
    ]);

    expect(document.plainText, 'Title\none\ntwo\ncode\nleft\nright\n');
  });
}
