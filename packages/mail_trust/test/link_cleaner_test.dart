// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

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

  group('a wrapped link with bad encoding', () {
    String unwrap(String url) => LinkWrappers.unwrap(Uri.parse(url)).toString();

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
      expect(LinkWrappers.unwrap(link).host, isNot('www.google.com'));
      expect(() => TrustChecker.checkLink(link), returnsNormally);
    });

    test('a dangerous destination is still found', () {
      final link = Uri.parse(
        'https://www.google.com/url?q=https://paypa1.com/login&x=%E9',
      );
      expect(TrustChecker.checkLink(link)?.level, TrustLevel.danger);
    });
  });
}
