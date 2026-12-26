// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:convert';
import 'dart:io';

import 'package:html/parser.dart' as html;
import 'package:mail_view/mail_view.dart';
import 'package:test/test.dart';

/// A real 1 x 1 PNG, in base64.
const _png =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==';

bool cut(String source, [HtmlTreeLimits limits = const HtmlTreeLimits()]) =>
    HtmlTree.parse(source, limits: limits).truncated;

/// A formatting element with many attributes, closed across blocks: the
/// parser copies it, with its attributes, again and again.
String copied(int attributes) =>
    '<b ${[for (var i = 0; i < attributes; i++) 'a$i'].join(' ')}>'
    '${'<div>' * 36}${'</b>' * 5}';

void main() {
  group('ordinary HTML', () {
    void expectSameTree(String source) {
      final tree = HtmlTree.parse(source);
      expect(tree.truncated, isFalse);
      expect(tree.document.outerHtml, html.parse(source).outerHtml);
    }

    test('wrongly nested tags are repaired as before', () {
      expectSameTree('<b><p>one</b> two</p><a href=x><div><a href=y>three');
      expectSameTree('<table>before<b>bold<tr><td>cell</b></table>after');
    });

    test('every fixture reads as before', () {
      var read = 0;
      final files = Directory('../../test-data/mail')
          .listSync(recursive: true)
          .whereType<File>();
      for (final file in files.where((f) => f.path.endsWith('.eml'))) {
        final part = MessageView.parse(file.readAsBytesSync()).message.htmlBody;
        if (part == null) continue;
        expectSameTree(part.decodeText().text);
        read++;
      }
      expect(read, greaterThan(0));
    });
  });

  group('characters written as numbers', () {
    String? textOf(String source) => HtmlTree.parse(source).document.body?.text;

    test('real ones are read, with any number of zeros', () {
      expect(textOf('a&#66;&#x43;&#x64;'), 'aBCd');
      expect(textOf('a&#${'0' * 40}66;&#x${'0' * 40}43;'), 'aBC');
      expect(textOf('a&#66 &#66'), 'aB B');
    });

    for (final (what, number) in [
      ('above U+10FFFF', '1114112'),
      ('above U+10FFFF, in hex', 'x110000'),
      ('half a surrogate pair', 'xD800'),
      ('the largest int', '9223372036854775807'),
      ('one above the largest int', '9223372036854775808'),
      ('the largest int in hex', 'x7FFFFFFFFFFFFFFF'),
      ('one above the largest int in hex', 'x8000000000000000'),
      ('far above any int', '99999999999999999999999'),
      ('far above any int, in hex', 'xFFFFffffFFFFffffFFFF'),
    ]) {
      test('$what is shown as unknown', () {
        expect(textOf('a&#$number;b'), 'a\uFFFDb');
        expect(textOf('a&#$number b'), 'a\uFFFD b');
        expect(textOf('a&#$number'), 'a\uFFFD');
        final link = HtmlTree.parse('<a title="1&#$number;2">x</a>');
        expect(
          link.document.querySelector('a')?.attributes['title'],
          '1\uFFFD2',
        );
      });
    }

    test('an email with one too long is read whole', () {
      final view = MessageView.parse(
        utf8.encode(
          'Content-Type: text/html\r\n\r\n'
          '<p>before &#99999999999999999999999; after</p>',
        ),
      );
      expect(view.body.plainText.trim(), 'before \uFFFD after');
    });
  });

  group('limits', () {
    test('300 elements may be open, not 301', () {
      // With html and body around them.
      expect(cut('<div>' * 298), isFalse);
      expect(cut('<div>' * 299), isTrue);
    });

    test('many elements are cut', () {
      expect(cut('<br>' * 300001), isTrue);
    });

    test('copies made to repair tags count with their attributes', () {
      expect(cut(copied(10)), isFalse);
      expect(cut(copied(9000)), isTrue);
    });

    test('end tags that close nothing are cut', () {
      expect(cut('${'<span>' * 290}${'</x>' * 200000}'), isTrue);
    });

    test('much content misplaced in a table is cut', () {
      expect(cut('<table>${'x<br>' * 20000}'), isTrue);
    });

    for (final (place, before) in [
      ('a tag', '<'),
      ('an end tag', '</'),
      ('a doctype', '<!doctype '),
      ('a public identifier in double quotes', '<!doctype html PUBLIC "'),
      ('a public identifier in single quotes', "<!doctype html PUBLIC '"),
      ('a system identifier in double quotes', '<!doctype html SYSTEM "'),
      ('a system identifier in single quotes', "<!doctype html SYSTEM '"),
      ('an end tag in a title', '<title></'),
      ('an end tag in a style', '<style></'),
      ('an end tag in a script', '<script></'),
      ('an end tag in a commented script', '<script><!--</'),
    ]) {
      // The steps add up to about half the length squared.
      test('the name of $place may have 9000 characters, not 11000', () {
        expect(cut('$before${'a' * 9000}>'), isFalse);
        expect(cut('$before${'a' * 11000}>'), isTrue);
      });
    }

    test('null characters count in a name', () {
      expect(cut('<a${'\u0000' * 11000}>'), isTrue);
      expect(cut('<!doctype a PUBLIC "${'\u0000' * 11000}">'), isTrue);
    });

    test('the identifiers of a doctype count one by one', () {
      final id = 'a' * 9000;
      expect(cut('<!doctype html PUBLIC "$id">'), isFalse);
      expect(cut('<!doctype html PUBLIC "$id" "$id">'), isTrue);
    });

    test('each name counts from its own start', () {
      expect(cut('<${'a' * 600}></${'a' * 600}>' * 50), isFalse);
      expect(cut('<title>${'</${'a' * 600} ' * 100}</title>'), isFalse);
    });

    test('many long names are cut', () {
      expect(cut('<title>${'</${'a' * 1000} ' * 200}</title>'), isTrue);
    });
  });

  group('the reader', () {
    RichDocument convert(String source) =>
        const HtmlConverter().convert(source);

    test('stops at the limit and keeps what it read', () {
      final document = convert(
        '<p>first</p>${'<div>' * 1000}${'</div>' * 1000}<p>after</p>',
      );
      expect(document.truncated, isTrue);
      expect(document.plainText.trim(), 'first');
    });

    test('shows an answer below a deep thread', () {
      for (final levels in [75, 240]) {
        final document = convert(
          '${'<div><blockquote><div><div>q<br>' * levels}'
          '${'</div></div></blockquote></div>' * levels}<p>answer</p>',
        );
        expect(document.plainText, contains('answer'), reason: '$levels');
        // The innermost quotes are left out.
        expect(document.truncated, isTrue);
      }
    });

    test('reads past 1000 open elements, not 1001', () {
      String after(int divs) =>
          convert('<p>first</p>${'<div>' * divs}${'</div>' * divs}<p>after</p>')
              .plainText;
      // With html and body around them.
      expect(after(998), contains('after'));
      expect(after(999), isNot(contains('after')));
    });

    test('keeps what comes before an endless name', () {
      final document = convert('<p>first</p><title></${'a' * 20000}');
      expect(document.truncated, isTrue);
      expect(document.plainText.trim(), 'first');
    });

    // Took far longer when the parser's work counted squared.
    test('reads endless nesting in good time', () {
      final watch = Stopwatch()..start();
      final document = convert('<p>first</p>${'<div>' * 20000}');
      expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
      expect(document.truncated, isTrue);
      expect(document.plainText.trim(), 'first');
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('decodes an image once, however often it is shown', () {
      final view = MessageView.parse(
        utf8.encode(
          [
            'Content-Type: multipart/related; boundary=b',
            '',
            '--b',
            'Content-Type: text/html',
            '',
            '<img src="cid:i">' * 3,
            '--b',
            'Content-Type: image/png',
            'Content-Transfer-Encoding: base64',
            'Content-ID: <i>',
            '',
            _png,
            '--b--',
            '',
          ].join('\r\n'),
        ),
      );
      final images = view.body.blocks
          .whereType<ParagraphBlock>()
          .expand((b) => b.inlines)
          .whereType<ImageInline>()
          .toList();
      expect(images, hasLength(3));
      expect(images[1].bytes, same(images.first.bytes));
      expect(images[2].bytes, same(images.first.bytes));
      expect(view.attachments, isEmpty);
    });
  });
}
