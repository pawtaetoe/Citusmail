// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:convert';

import 'package:mail_trust/mail_trust.dart';
import 'package:mail_trust/src/link_wrappers.dart';
import 'package:test/test.dart';

void main() {
  /// The cleaned link and the removed names, joined for easy comparing.
  (String, String) clean(String url) {
    final r = LinkCleaner.clean(Uri.parse(url));
    return (r.link.toString(), r.removed.join(','));
  }

  test('tracking parameters go, the rest stays as written', () {
    expect(
      clean(
        'https://shop.example/deals?utm_source=newsletter&id=7&UTM_Medium=email'
        '&q=a%20b&fbclid=xyz&mc_eid=abc#top',
      ),
      (
        'https://shop.example/deals?id=7&q=a%20b#top',
        'utm_source,UTM_Medium,fbclid,mc_eid',
      ),
    );
  });

  test('nothing to remove: unchanged', () {
    for (final url in [
      'https://shop.example/deals?id=7',
      'https://shop.example/',
      'mailto:a@b.example?subject=utm_source',
    ]) {
      expect(clean(url), (url, ''), reason: url);
    }
  });

  test('only tracking parameters: the question mark goes too', () {
    expect(clean('https://shop.example/p?utm_campaign=x&_hsenc=y'), (
      'https://shop.example/p',
      'utm_campaign,_hsenc',
    ));
  });

  test('broken encoding in a name does not throw', () {
    expect(clean('https://shop.example/p?a=%E0%A4&utm_id=2').$2, 'utm_id');
  });

  test('a name that is not UTF-8 is kept as written', () {
    expect(clean('https://shop.example/p?caf%E9=1&utm_id=2'), (
      'https://shop.example/p?caf%E9=1',
      'utm_id',
    ));
  });

  test('a Proofpoint v3 link stays whole: tracking is inside it', () {
    for (final url in [
      r'https://urldefense.com/v3/__https://www.example.com/a?id=7&utm_source=news__;!!Org!sig$',
      r'https://URLDEFENSE.com/v3/__https://www.example.com/a?utm_source=news__;!!Org!sig$',
    ]) {
      final link = Uri.parse(url);
      final r = LinkCleaner.clean(link);
      expect(r.link, link, reason: url);
      expect(r.removed, isEmpty, reason: url);
    }
  });

  test('only Proofpoint itself is left alone', () {
    expect(clean('https://urldefense.com.evil.example/v3/__a?utm_id=2'), (
      'https://urldefense.com.evil.example/v3/__a',
      'utm_id',
    ));
  });

  group('a wrapped link with bad encoding', () {
    String unwrap(String url) =>
        LinkWrappers.unwrap(Uri.parse(url)).single.toString();

    for (final (service, wrapper) in [
      (
        'Safe Links',
        'https://eu.safelinks.protection.outlook.com/?url=https%3A%2F%2Fa.example%2Fb',
      ),
      (
        'Proofpoint',
        'https://urldefense.proofpoint.com/v2/url?u=https-3A__a.example_b',
      ),
      ('Google', 'https://www.google.com/url?q=https://a.example/b'),
      (
        'Barracuda',
        'https://linkprotect.cudasvc.com/url?a=https://a.example/b',
      ),
    ]) {
      test('$service: another parameter changes nothing', () {
        expect(unwrap('$wrapper&x=%E9'), 'https://a.example/b');
        expect(unwrap('$wrapper&%E9=x'), 'https://a.example/b');
        expect(
          unwrap(wrapper.replaceFirst('?', '?x=%E9&')),
          'https://a.example/b',
        );
      });

      test('$service: the destination keeps its site', () {
        // U+FFFD stands in for what can't be read.
        expect(unwrap('$wrapper%E9'), 'https://a.example/b%EF%BF%BD');
        expect(unwrap('$wrapper%25'), startsWith('https://a.example/b'));
      });
    }

    test('Proofpoint: its own escapes, broken or left out', () {
      const wrapper =
          'https://urldefense.proofpoint.com/v2/url?u=https-3A__a.example_b';
      expect(unwrap('$wrapper-E9'), 'https://a.example/b%EF%BF%BD');
      expect(unwrap('$wrapper-zz'), 'https://a.example/b%25zz');
      expect(unwrap('$wrapper-'), 'https://a.example/b%25');
      expect(unwrap('$wrapper%C3%A9'), 'https://a.example/b%C3%A9');
      expect(unwrap('$wrapper%2Bc-2Bd'), 'https://a.example/b+c+d');
    });

    test('letters of other alphabets in the site stay readable', () {
      expect(
        unwrap('https://www.google.com/url?q=https://%D0%B0.example/&x=%E9'),
        Uri.parse('https://\u0430.example/').toString(),
      );
    });

    test('a site that is not UTF-8 does not throw', () {
      final link = Uri.parse(
        'https://www.google.com/url?q=https://a%E9.example',
      );
      expect(LinkWrappers.unwrap(link).single.host, isNot('www.google.com'));
      expect(() => TrustChecker.checkLink(link), returnsNormally);
    });

    test('a dangerous destination is still found', () {
      final link = Uri.parse(
        'https://www.google.com/url?q=https://paypa1.com/login&x=%E9',
      );
      expect(TrustChecker.checkLink(link)?.level, TrustLevel.danger);
    });
  });

  group('a Proofpoint v3 link', () {
    String unwrap(String wrapped) =>
        LinkWrappers.unwrap(Uri.parse('https://urldefense.com/v3/__$wrapped'))
            .single
            .toString();

    test('keeps the query and fragment of its destination', () {
      expect(
        unwrap(r'https://a.example/b?c=d&e=f__;!!Org!Id$'),
        'https://a.example/b?c=d&e=f',
      );
      expect(unwrap('https://a.example/b#c__;!!Org'), 'https://a.example/b#c');
    });

    test('one star is one left-out character', () {
      // "Iys" is "#+" in base64.
      expect(
        unwrap(r'https://a.example/b*c*d__;Iys!!Org!Id$'),
        'https://a.example/b#c+d',
      );
    });

    test('two stars and a letter are a run of bytes', () {
      // "KysrIw" is "+++#": "**B" takes three, the last star one.
      expect(
        unwrap('https://a.example/?q=**Bb*c__;KysrIw!!Org'),
        'https://a.example/?q=+++b#c',
      );
      // "Kys" is "++": "**A" takes both.
      expect(
        unwrap('https://a.example/?q=**A__;Kys!!Org'),
        'https://a.example/?q=++',
      );
    });

    test('the longest run is 65 bytes', () {
      final left = base64Url.encode(utf8.encode('${'+' * 65}#'));
      expect(
        unwrap('https://a.example/?q=**_*b__;$left!!Org'),
        'https://a.example/?q=${'+' * 65}#b',
      );
    });

    test('letters of other alphabets come back, also across runs', () {
      // "0LDQsQ" is the UTF-8 of two Cyrillic letters, two bytes each.
      expect(
        unwrap('https://**C.example/__;0LDQsQ!!Org'),
        Uri.parse('https://\u0430\u0431.example/').toString(),
      );
      expect(
        unwrap('https://**B*.example/__;0LDQsQ!!Org'),
        Uri.parse('https://\u0430\u0431.example/').toString(),
      );
    });

    test('stars stay when what they stand for is missing', () {
      expect(unwrap('https://a.example/*b__;!!Org'), 'https://a.example/*b');
      expect(unwrap('https://a.example/*b__;A!!Org'), 'https://a.example/*b');
      expect(
        unwrap('https://a.example/**Bb__;Iw!!Org'),
        'https://a.example/**Bb',
      );
    });

    test('without an end it is not taken for a wrapper', () {
      const link = 'https://a.example/b?c=d';
      expect(unwrap(link), 'https://urldefense.com/v3/__$link');
    });

    test('its destination is checked', () {
      LinkVerdict? check(String wrapped) => TrustChecker.checkLink(
        Uri.parse('https://urldefense.com/v3/__$wrapped'),
      );
      expect(
        check('https://paypa1.com/login?a=b__;!!x')?.level,
        TrustLevel.danger,
      );
      // "0LA" is a Cyrillic letter that looks like "a".
      expect(check('https://p**Aypal.com/__;0LA!!x')?.level, TrustLevel.danger);
      expect(check('https://www.paypal.com/login?a=b__;!!x'), isNull);
    });
  });

  group('a wrapped link naming several destinations', () {
    const wrappers = [
      ('Safe Links', 'https://eu.safelinks.protection.outlook.com/?', 'url'),
      ('Proofpoint', 'https://urldefense.proofpoint.com/v2/url?', 'u'),
      ('Google', 'https://www.google.com/url?', 'q'),
      ('Barracuda', 'https://linkprotect.cudasvc.com/url?', 'a'),
    ];
    // The dangerous one, as each service writes it.
    String bad(String name) =>
        name == 'u' ? 'https-3A__paypa1.com' : 'https://paypa1.com';
    String good(String name) =>
        name == 'u' ? 'https-3A__a.example' : 'https://a.example';
    TrustLevel? level(String link) =>
        TrustChecker.checkLink(Uri.parse(link))?.level;

    for (final (service, start, name) in wrappers) {
      test('$service: each one is checked, whatever the order', () {
        expect(
          level('$start$name=${bad(name)}&$name=${good(name)}'),
          TrustLevel.danger,
        );
        expect(
          level('$start$name=${good(name)}&$name=${bad(name)}'),
          TrustLevel.danger,
        );
      });

      test('$service: harmless ones are not flagged', () {
        expect(level('$start$name=${good(name)}&$name=${good(name)}'), isNull);
        expect(level('$start$name=${good(name)}&$name=${good(name)}2'), isNull);
        expect(level('$start$name=${good(name)}&$name=x'), isNull);
        expect(level('$start$name=${good(name)}&$name='), isNull);
      });
    }

    test('a value that is no address does not hide one that is', () {
      expect(
        level('https://www.google.com/url?q=https://paypa1.com&q=x'),
        TrustLevel.danger,
      );
    });

    test('Google: both of its parameters are checked', () {
      expect(
        level('https://www.google.com/url?q=words&url=https://paypa1.com'),
        TrustLevel.danger,
      );
      expect(
        level(
          'https://www.google.com/url?q=https://a.example'
          '&url=https://paypa1.com',
        ),
        TrustLevel.danger,
      );
    });

    test('also inside another wrapper', () {
      final inner = Uri.encodeQueryComponent(
        'https://www.google.com/url?q=https://paypa1.com&q=https://a.example',
      );
      expect(
        level('https://eu.safelinks.protection.outlook.com/?url=$inner'),
        TrustLevel.danger,
      );
    });

    test('only more than ten are suspicious in themselves', () {
      String link(int count) {
        final values = [
          for (var i = 0; i < count; i++) 'q=https://a$i.example',
        ];
        return 'https://www.google.com/url?${values.join('&')}';
      }

      expect(level(link(10)), isNull);
      expect(level(link(11)), TrustLevel.danger);
    });
  });
}
