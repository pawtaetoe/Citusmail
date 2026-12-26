// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:mail_view/mail_view.dart';
import 'package:test/test.dart';

void main() {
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
