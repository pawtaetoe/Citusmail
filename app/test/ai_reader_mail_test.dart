// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:citusmail/src/core/text/mail_text.dart';
import 'package:citusmail/src/features/ai/state/ai_reader_mail.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_view/mail_view.dart';

MailAddress _from(String? name) =>
    MailAddress(localPart: 'bob', domain: 'x.example', displayName: name);

void main() {
  test('an address is shown with its trimmed name, when it has one', () {
    expect(MailText.address(_from(' Bob ')), 'Bob <bob@x.example>');
    expect(MailText.address(_from('  ')), 'bob@x.example');
    expect(MailText.address(_from(null)), 'bob@x.example');
  });

  test('the text sent takes every block in order, quotes by choice', () {
    final body = RichDocument([
      const HeadingBlock(1, [TextRun('Title')]),
      const QuoteBlock([
        ParagraphBlock([TextRun('quoted')]),
      ]),
      const ListBlock(
        ordered: false,
        items: [
          [PreformattedBlock('code')],
        ],
      ),
      const RuleBlock(),
      TableBlock([
        [
          TableCell([
            ParagraphBlock([
              TextRun('form', link: Uri.parse('https://a.example/f')),
            ]),
          ]),
        ],
      ]),
    ]);

    expect(
      AiReaderMail.text(body),
      'Title\n\nquoted\n\ncode\n\nform (https://a.example/f)',
    );
    expect(
      AiReaderMail.text(body, quotes: false),
      'Title\n\ncode\n\nform (https://a.example/f)',
    );
  });
}
