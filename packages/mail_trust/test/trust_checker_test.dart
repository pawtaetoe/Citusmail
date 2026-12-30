// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:mail_trust/mail_trust.dart';
import 'package:mail_view/mail_view.dart';
import 'package:test/test.dart';

final fixtureDir = Directory('../../test-data/mail');

MessageView fixture(String path) =>
    MessageView.parse(File('${fixtureDir.path}/$path').readAsBytesSync());

MessageView mail(String headers, {String html = '<p>Hello</p>'}) =>
    MessageView.parse(
      Uint8List.fromList(
        utf8.encode(
          '${headers.trim()}\n'
          'Content-Type: text/html; charset=utf-8\n\n$html\n',
        ),
      ),
    );

const trusted = TrustContext(trustedAuthServId: 'mail.citusmail.test');
const checker = TrustChecker();

Set<FindingKind> kinds(TrustReport r) => {for (final f in r.findings) f.kind};

void main() {
  group('Authentication-Results', () {
    test('parses results, properties and comments', () {
      final r = AuthenticationResults.parse(
        'Mail.Citusmail.Test 1; (checked (twice)) spf=fail smtp.mailfrom=x@mailbox.example; '
        'dkim=pass (2048-bit) header.d=shop.example header.s="mail"; '
        'dmarc=fail (p=REJECT) header.from=mailbox.example',
      )!;
      expect(r.authServId, 'mail.citusmail.test');
      expect(r.spf!.failed, isTrue);
      expect(r.spf!.domain, 'mailbox.example');
      expect(r.dkim.single.passed, isTrue);
      expect(r.dkim.single.domain, 'shop.example');
      expect(r.dkim.single.properties['header.s'], 'mail');
      expect(r.dmarc!.failed, isTrue);
      expect(r.dmarc!.domain, 'mailbox.example');
    });

    test('"none" and junk are harmless', () {
      expect(AuthenticationResults.parse('mx.example; none')!.results, isEmpty);
      expect(AuthenticationResults.parse(''), isNull);
      expect(AuthenticationResults.parse(';;;'), isNull);
      expect(AuthenticationResults.parse('x; =; dkim=; spf'), isNotNull);
      expect(AuthenticationResults.parse('(' * 10000), isNull);
    });

    test('the server id is learned from most recent mail', () {
      String ar(String id) => '$id; spf=pass smtp.mailfrom=a.example';
      expect(
        AuthServIds.learn([for (var i = 0; i < 19; i++) ar('mx.me')]),
        isNull,
      );
      expect(
        AuthServIds.learn([for (var i = 0; i < 20; i++) ar('mx.me')]),
        'mx.me',
      );
      expect(
        AuthServIds.learn([
          for (var i = 0; i < 22; i++) ar('mx.me'),
          for (var i = 0; i < 20; i++) null,
        ]),
        isNull,
        reason: 'only 52% carry it',
      );
      expect(
        AuthServIds.learn([
          for (var i = 0; i < 30; i++) ar('MX.me'),
          ar('evil.example'),
          null,
        ]),
        'mx.me',
      );
    });

    test('a few forged headers on a sparse inbox teach nothing', () {
      // A new account on a server that writes no header: five messages
      // from one sender, each with a made-up id at the top, are the whole
      // sample. Not enough, unless the id names the account's own server.
      final forged = [
        for (var i = 0; i < 5; i++)
          'whatever.example; dkim=pass header.d=victimcorp.example',
        null,
        null,
      ];
      expect(AuthServIds.learn(forged), isNull);
      expect(
        AuthServIds.learn(forged, serverHosts: {'imap.user.example'}),
        isNull,
      );
      final own = [
        for (var i = 0; i < 5; i++)
          'mx.user.example; dkim=pass header.d=shop.example',
        null,
        null,
      ];
      expect(AuthServIds.learn(own), isNull);
      expect(
        AuthServIds.learn(own, serverHosts: {'imap.user.example'}),
        'mx.user.example',
        reason: 'same domain as the account\'s IMAP server',
      );
      expect(
        AuthServIds.learn(own, serverHosts: {'MX.User.Example'}),
        'mx.user.example',
      );
      expect(
        AuthServIds.learn(own, serverHosts: {'imap.hoster.example'}),
        isNull,
      );
      expect(
        AuthServIds.namesServer('mail.co.uk', {'imap.shop.co.uk'}),
        isFalse,
      );
    });

    test('results below a different id are not trusted', () {
      final values = [
        'mx.me; spf=pass smtp.mailfrom=a.example',
        'forged.example; dmarc=pass header.from=paypal.com',
        'mx.me; dmarc=pass header.from=paypal.com',
      ];
      final trustedResults = AuthServIds.trusted(values, 'mx.me');
      expect(trustedResults, hasLength(1));
      expect(AuthServIds.trusted(values, null), isEmpty);
      expect(AuthServIds.trusted(values.reversed, 'mx.me'), hasLength(1));
    });

    test('only the topmost header counts, even under the trusted id', () {
      // The server wrote the first header on arrival; the sender wrote the
      // second one, claiming the server's name, before sending.
      const genuine =
          'mx.me; spf=none smtp.mailfrom=attacker.example; dkim=none; '
          'dmarc=none header.from=victimcorp.example';
      final values = [
        genuine,
        'mx.me; dkim=pass header.d=victimcorp.example header.s=sel',
      ];
      final trustedResults = AuthServIds.trusted(values, 'mx.me');
      expect(trustedResults, hasLength(1));
      expect(trustedResults.single.dkim.where((d) => d.passed), isEmpty);
    });

    test('a forged pass under the server\'s own header is not verified', () {
      const context = TrustContext(trustedAuthServId: 'mx.user.example');
      const headers =
          'From: Billing <billing@victimcorp.example>\n'
          'To: user@user.example\n'
          'Subject: Invoice\n'
          'Authentication-Results: mx.user.example; spf=none '
          'smtp.mailfrom=attacker.example; dkim=none; dmarc=none '
          'header.from=victimcorp.example\n';
      const forgedHeader =
          'Authentication-Results: mx.user.example; dkim=pass '
          'header.d=victimcorp.example header.s=sel\n'
          'DKIM-Signature: v=1; a=rsa-sha256; d=victimcorp.example; s=sel; '
          'h=from:to:subject:list-unsubscribe:list-unsubscribe-post; '
          'bh=x; b=y\n'
          'List-Unsubscribe: <https://attacker.example/u>\n'
          'List-Unsubscribe-Post: List-Unsubscribe=One-Click\n';

      final forged = checker.check(mail(headers + forgedHeader), context);
      expect(forged.verified, isFalse);
      expect(forged.dkimPasses, isEmpty);

      final genuine = checker.check(mail(headers), context);
      expect(genuine.verified, isFalse);

      // The server's own pass, at the top, still verifies the sender.
      final passed = checker.check(
        mail(
          'From: Billing <billing@victimcorp.example>\n'
          'To: user@user.example\n'
          'Subject: Invoice\n'
          'Authentication-Results: mx.user.example; dkim=pass '
          'header.d=victimcorp.example header.s=sel\n',
        ),
        context,
      );
      expect(passed.verified, isTrue);
      expect(passed.dkimPasses, hasLength(1));
    });

    group('verified speaks of the one author checked:', () {
      const sender = 'From: Ann <ann@news.shop.example>\n';
      const second = 'From: Eve <eve@evil.example>\n';
      const dmarc = 'dmarc=pass header.from=news.shop.example';
      const dkim = 'dkim=pass header.d=shop.example';
      for (final (name, from, result, expected) in [
        ('its DMARC pass', sender, dmarc, true),
        ('a DMARC pass naming no domain', sender, 'dmarc=pass', true),
        ('its DKIM pass', sender, dkim, true),
        (
          'a DMARC pass for another domain',
          sender,
          'dmarc=pass header.from=evil.example',
          false,
        ),
        (
          'two addresses, DMARC',
          'From: <ann@news.shop.example>, <eve@evil.example>\n',
          dmarc,
          false,
        ),
        ('two From headers, DMARC', '$sender$second', dmarc, false),
        ('two From headers, DKIM', '$sender$second', dkim, false),
        ('no From header', '', 'dmarc=pass', false),
      ]) {
        test('$name: ${expected ? 'yes' : 'no'}', () {
          final report = checker.check(
            mail(
              '${from}To: me@citusmail.test\n'
              'Authentication-Results: mail.citusmail.test; $result\n',
            ),
            trusted,
          );
          expect(report.verified, expected);
        });
      }
    });
  });

  group('fixtures', () {
    test('phishing with a mismatched link is dangerous', () {
      final report = checker.check(
        fixture('security/phishing-link-mismatch.eml'),
        trusted,
      );
      expect(report.level, TrustLevel.danger);
      expect(
        kinds(report),
        containsAll([
          FindingKind.failedVerification,
          FindingKind.impersonatedBrand,
          FindingKind.deceptiveLink,
        ]),
      );
      final link = report.link(
        Uri.parse('https://paypa1-login.example/verify?id=1'),
      )!;
      expect(link.level, TrustLevel.danger);
      expect(link.reasons, contains(contains('imitates PayPal')));
      expect(link.reasons, contains(contains('shows www.paypal.com')));
      expect(report.verified, isFalse);
    });

    test('without a learned server id, verification is skipped', () {
      final report = checker.check(
        fixture('security/phishing-link-mismatch.eml'),
      );
      expect(kinds(report), isNot(contains(FindingKind.failedVerification)));
      expect(
        report.level,
        TrustLevel.danger,
        reason: 'the brand claim remains',
      );
    });

    test('a punycode lookalike sender is dangerous', () {
      final report = checker.check(fixture('security/punycode-lookalike.eml'));
      expect(report.level, TrustLevel.danger);
      expect(kinds(report), contains(FindingKind.mixedScripts));
      expect(report.findings.first.message, contains('"apple.example"'));
      expect(
        report.findings.where((f) => f.kind == FindingKind.impersonatedBrand),
        isEmpty,
        reason: 'one trick, one finding',
      );
      final link = report.link(
        Uri.parse('https://xn--pple-43d.example/account'),
      );
      expect(link?.level, TrustLevel.danger);
    });

    test('risky attachments are each flagged', () {
      final report = checker.check(fixture('security/risky-attachments.eml'));
      expect(report.attachment('invoice.pdf.exe')?.level, TrustLevel.danger);
      expect(report.attachment('terms.docm')?.level, TrustLevel.caution);
      expect(report.attachment('invoice.html')?.level, TrustLevel.caution);
      expect(report.level, TrustLevel.danger);
      expect(report.findings.single.message, contains('3 attachments'));
    });

    test('a verified newsletter is fine, its failing copy is not', () {
      final good = checker.check(
        fixture('newsletters/one-click-unsubscribe.eml'),
        trusted,
      );
      expect(good.level, TrustLevel.ok);
      expect(good.verified, isTrue);
      expect(good.dkimPasses.single.domain, 'shop.example');
      expect(good.dkimPasses.single.properties['header.s'], 'mail');
      expect(good.findings, isEmpty);

      final bad = checker.check(
        fixture('newsletters/one-click-dkim-fail.eml'),
        trusted,
      );
      expect(bad.verified, isFalse);
      expect(bad.findings.single.kind, FindingKind.failedVerification);
      expect(
        bad.level,
        TrustLevel.caution,
        reason: 'has List-Id: lists can break DMARC',
      );
    });

    test('ordinary fixtures raise nothing', () {
      for (final path in [
        'people/plain-text.eml',
        'people/html-alternative.eml',
        'people/attachment-inline-image.eml',
        'notifications/github.eml',
        'notifications/bank-alert.eml',
      ]) {
        expect(checker.check(fixture(path)).findings, isEmpty, reason: path);
      }
    });
  });

  group('sender', () {
    test('a brand name from a free mail address', () {
      final r = checker.check(
        mail('From: PayPal Service <paypal.help@gmail.example>'),
      );
      expect(r.findings.single.kind, FindingKind.impersonatedBrand);
      expect(r.level, TrustLevel.danger);
    });

    test('the brand writing from its own domain is fine', () {
      for (final from in [
        'PayPal <service@paypal.com>',
        'PayPal <service@mail.paypal.de>',
        'Amazon.co.uk <ship@amazon.co.uk>',
        'Microsoft account team <x@accountprotection.microsoft.com>',
        'Instagram <security@mail.instagram.com>',
      ]) {
        expect(
          checker.check(mail('From: $from')).findings,
          isEmpty,
          reason: from,
        );
      }
    });

    test('an ordinary word as a brand only gets a caution', () {
      final r = checker.check(mail('From: Chase <chase@friends.example>'));
      expect(r.level, TrustLevel.caution);
    });

    test('an address in the display name that is not the sender', () {
      final r = checker.check(
        mail('From: "service@paypal.com" <x@mailbox.example>'),
      );
      expect(kinds(r), contains(FindingKind.addressInName));
      expect(r.level, TrustLevel.danger);
      final plain = checker.check(
        mail('From: "bob@work.example" <bob@home.example>'),
      );
      expect(plain.level, TrustLevel.caution);
      final same = checker.check(
        mail('From: "bob@example.com" <bob@mail.example.com>'),
      );
      expect(same.findings, isEmpty);
    });

    test('a lookalike of the user\'s own domain', () {
      final r = checker.check(
        mail('From: Robin <me@foqlane.cc>\n'),
        const TrustContext(ownDomains: {'foglane.cc'}),
      );
      expect(r.findings, isEmpty, reason: 'q is not a lookalike of g');
      final r2 = checker.check(
        mail('From: Robin <me@f0glane.cc>'),
        const TrustContext(ownDomains: {'foglane.cc'}),
      );
      expect(r2.findings.single.kind, FindingKind.lookalikeDomain);
      final own = checker.check(
        mail('From: Robin <me@foglane.cc>'),
        const TrustContext(ownDomains: {'foglane.cc'}),
      );
      expect(own.findings, isEmpty);
    });

    test('SPF failure without DMARC is a caution', () {
      final r = checker.check(
        mail(
          'Authentication-Results: mail.citusmail.test; spf=fail smtp.mailfrom=bob@shop.example\n'
          'From: Bob <bob@shop.example>',
        ),
        trusted,
      );
      expect(r.findings.single.kind, FindingKind.failedVerification);
      expect(r.level, TrustLevel.caution);
    });

    test('forwarded mail whose ARC chain checked out: caution only', () {
      final r = checker.check(
        mail(
          'Authentication-Results: mail.citusmail.test; arc=pass; '
          'dmarc=fail header.from=openrouter.ai\n'
          'From: OpenRouter Team <welcome@openrouter.ai>',
        ),
        trusted,
      );
      expect(r.level, TrustLevel.caution);
      expect(r.findings.single.message, contains('forwarded'));
    });

    test('ARC counts only from the user\'s own server', () {
      final r = checker.check(
        mail(
          'Authentication-Results: mail.citusmail.test; dmarc=fail header.from=openrouter.ai\n'
          'Authentication-Results: mx.attacker.example; arc=pass\n'
          'From: OpenRouter Team <welcome@openrouter.ai>',
        ),
        trusted,
      );
      expect(r.level, TrustLevel.danger);
      final failed = checker.check(
        mail(
          'Authentication-Results: mail.citusmail.test; arc=fail; '
          'dmarc=fail header.from=openrouter.ai\n'
          'From: OpenRouter Team <welcome@openrouter.ai>',
        ),
        trusted,
      );
      expect(failed.level, TrustLevel.danger);
    });

    test('a forged pass below the real result changes nothing', () {
      final r = checker.check(
        mail(
          'Authentication-Results: mail.citusmail.test; dmarc=fail header.from=paypal.com\n'
          'Authentication-Results: mail.citusmail.test.evil.example; dmarc=pass header.from=paypal.com\n'
          'From: PayPal <service@paypal.com>',
        ),
        trusted,
      );
      expect(r.level, TrustLevel.danger);
      expect(r.verified, isFalse);
    });

    test('a forged result on top is ignored entirely', () {
      final r = checker.check(
        mail(
          'Authentication-Results: mx.attacker.example; dmarc=pass header.from=paypal.com\n'
          'Authentication-Results: mail.citusmail.test; dmarc=fail header.from=paypal.com\n'
          'From: PayPal <service@paypal.com>',
        ),
        trusted,
      );
      expect(r.verified, isFalse);
      expect(r.findings, isEmpty, reason: 'the trusted result is not on top');
    });
  });

  group('a link on its own', () {
    test('the message link checks, without shown text', () {
      expect(
        TrustChecker.checkLink(Uri.parse('https://openrouter.ai/unsub?x=1')),
        isNull,
      );
      expect(
        TrustChecker.checkLink(Uri.parse('https://paypa1.com/u'))!.level,
        TrustLevel.danger,
      );
      expect(
        TrustChecker.checkLink(Uri.parse('https://user@evil.example/u'))!.level,
        TrustLevel.danger,
      );
      expect(
        TrustChecker.checkLink(Uri.parse('http://203.0.113.9/u'))!.level,
        TrustLevel.caution,
      );
      expect(TrustChecker.checkLink(Uri.parse('mailto:u@x.example')), isNull);
    });
  });

  group('what the message says and whom it was sent to', () {
    const context = TrustContext(trustedAuthServId: 'mail.citusmail.test');

    test('an outsider naming your institution, with a form: red', () {
      final r = checker.check(
        fixture('security/org-impersonation-form.eml'),
        context,
      );
      expect(r.level, TrustLevel.danger);
      expect(kinds(r), {
        FindingKind.namesOwnOrganisation,
        FindingKind.speaksForBrand,
        FindingKind.hiddenRecipients,
        FindingKind.formLink,
      });
      final org = r.findings.firstWhere(
        (f) => f.kind == FindingKind.namesOwnOrganisation,
      );
      expect(org.message, contains('East Institute of Technology'));
      expect(org.message, contains('eit.easttech.edu.sg'));
      expect(
        r.findings
            .firstWhere((f) => f.kind == FindingKind.speaksForBrand)
            .message,
        allOf(contains('Microsoft'), contains('IBM')),
      );
      // The form link warns when tapped too.
      expect(
        r.link(Uri.parse('https://forms.gle/AbCdEfGh123'))!.level,
        TrustLevel.caution,
      );
    });

    test('your institution writing to you is not flagged', () {
      final r = checker.check(
        mail(
          'From: Registry <registry@easttech.edu.sg>\n'
          'To: <2500123@eit.easttech.edu.sg>\n'
          'Subject: East Institute of Technology: exam timetable',
        ),
        context,
      );
      expect(r.findings, isEmpty);
    });

    test('a claim alone, addressed to you: only worth a look', () {
      final r = checker.check(
        mail(
          'From: Events <events@partner.example>\n'
          'To: <2500123@eit.easttech.edu.sg>\n'
          'Subject: Workshop for East Institute of Technology students',
        ),
        context,
      );
      expect(kinds(r), {FindingKind.namesOwnOrganisation});
      expect(r.level, TrustLevel.caution);
    });

    group('a government agency naming your organisation', () {
      TrustReport from(
        String address,
        String results, {
        String html = '<p>Hello</p>',
        TrustContext known = context,
      }) => checker.check(
        mail(
          'Authentication-Results: $results\n'
          'From: $address\n'
          'To: <ana@foglane.example>\n'
          'Subject: Annual return due for FOGLANE',
          html: html,
        ),
        known,
      );
      const agency = 'Registry <no-reply@agency.gov.sg>';
      const id = 'mail.citusmail.test';
      const dmarc = '$id; dmarc=pass header.from=agency.gov.sg';

      test('confirmed by your server: no warning', () {
        for (final results in [
          dmarc,
          '$id; dkim=pass header.d=mail.agency.gov.sg',
        ]) {
          expect(from(agency, results).findings, isEmpty, reason: results);
        }
      });

      test('not confirmed: still warned', () {
        for (final results in [
          '$id; none',
          '$id; spf=pass smtp.mailfrom=agency.gov.sg',
          '$id; dkim=pass header.d=mailer.example',
          '$id; dkim=pass header.d=other.gov.sg',
          '$id; dmarc=pass header.from=mailer.example',
          '$id; dmarc=fail; dkim=pass header.d=agency.gov.sg',
          // Written by the sender, not the user's server.
          'mx.evil.example; dmarc=pass header.from=agency.gov.sg',
        ]) {
          expect(
            kinds(from(agency, results)),
            contains(FindingKind.namesOwnOrganisation),
            reason: results,
          );
        }
        expect(
          kinds(from(agency, dmarc, known: const TrustContext())),
          contains(FindingKind.namesOwnOrganisation),
          reason: 'own server not known yet',
        );
      });

      test('a second author: still warned', () {
        expect(
          kinds(from('$agency, <x@evil.example>', dmarc)),
          contains(FindingKind.namesOwnOrganisation),
        );
      });

      test('a confirmed lookalike ending: still warned', () {
        for (final domain in ['gov-sg.example', 'agency.gov.sg.evil.example']) {
          expect(
            kinds(from('<a@$domain>', '$id; dmarc=pass header.from=$domain')),
            contains(FindingKind.namesOwnOrganisation),
            reason: domain,
          );
        }
      });

      test('a free form in it is still pointed out', () {
        final r = from(
          agency,
          dmarc,
          html: '<a href="https://forms.gle/AbCdEfGh123">Reply</a>',
        );
        expect(kinds(r), {FindingKind.formLink});
        expect(r.level, TrustLevel.caution);
      });
    });

    test('a form link alone: amber, not red', () {
      final r = checker.check(
        mail(
          'From: Ana <ana@club.example>\nTo: <bob@club.example>',
          html: '<a href="https://docs.google.com/forms/d/x/viewform">Sign up</a>',
        ),
        context,
      );
      expect(kinds(r), {FindingKind.formLink});
      expect(r.level, TrustLevel.caution);
    });

    test('a wrapped form link is judged as the plain one', () {
      const form = 'https://forms.gle/abc';
      final encoded = Uri.encodeQueryComponent(form);
      TrustReport scam(String link) => checker.check(
        mail(
          'From: Support team <a@sender.example>\nTo: <bob@club.example>\n'
          'Subject: PayPal account',
          html:
              '<p>Your PayPal account is limited.</p>'
              '<a href="$link">Confirm</a>',
        ),
        context,
      );
      List<(FindingKind, TrustLevel, String)> findings(TrustReport r) => [
        for (final f in r.findings) (f.kind, f.level, f.message),
      ];
      final plain = scam(form);
      expect(plain.level, TrustLevel.danger);

      for (final link in [
        'https://eu.safelinks.protection.outlook.com/?url=$encoded',
        'https://www.google.com/url?q=$encoded',
      ]) {
        final r = scam(link);
        expect(r.level, TrustLevel.danger, reason: link);
        expect(findings(r), findings(plain), reason: link);
        final verdict = r.link(Uri.parse(link))!;
        expect(verdict.level, TrustLevel.caution, reason: link);
        expect(
          verdict.reasons,
          plain.link(Uri.parse(form))!.reasons,
          reason: link,
        );
      }
    });

    test('app store badges in a footer do not speak for Google', () {
      final r = checker.check(
        mail(
          'From: Shop <news@shop.example>\nTo: <bob@club.example>',
          html:
              '<p>Our news</p><p>Get it on Google Play</p>'
              '<p>Download on the App Store</p>',
        ),
        context,
      );
      expect(r.findings, isEmpty);
    });

    test('initials need three letters; free mail names no institution', () {
      expect(
        ContentSignals.namedOrganisation('Hello Bob Smith', [
          'bs.example.org',
          'gmail.com',
        ]),
        isNull,
      );
      expect(
        ContentSignals.namedOrganisation('Notice from NUS', ['u.nus.edu']),
        (name: 'NUS', host: 'u.nus.edu'),
      );
    });

    test('your own mail to a Bcc list is not "hidden recipients"', () {
      final r = checker.check(
        mail(
          'From: Bob <bob@club.example>\nTo: undisclosed-recipients:;\n'
          'Subject: Meeting',
        ),
        const TrustContext(ownDomains: {'club.example'}),
      );
      expect(r.findings, isEmpty);
    });
  });

  group('links', () {
    TrustReport links(String html) =>
        checker.check(mail('From: Shop <news@shop.example>', html: html));

    test('the red finding quotes the reason that made it red', () {
      String quoted(String html) =>
          links(html).findings
              .firstWhere((f) => f.kind == FindingKind.deceptiveLink)
              .message;
      // One link: the numeric address is named first.
      expect(
        quoted(
          '<a href="https://www.google.com/url?q=https://10.1.2.3'
          '&url=https://paypa1.com">Open</a>',
        ),
        contains('imitates PayPal'),
      );
      // One address under two texts: the milder text comes first.
      expect(
        quoted(
          '<a href="https://a.example">www.wikipedia.org</a><p>or</p>'
          '<a href="https://a.example">www.paypal.com</a>',
        ),
        contains('shows www.paypal.com'),
      );
    });

    test('a tracking redirect is only flagged when tapped', () {
      final r = links(
        '<a href="https://click.mailer.example/abc">www.example.com</a>',
      );
      expect(r.level, TrustLevel.ok);
      final link = r.link(Uri.parse('https://click.mailer.example/abc'))!;
      expect(link.level, TrustLevel.caution);
      expect(link.reasons.single, contains('shows www.example.com'));
    });

    test('a link showing a brand domain going elsewhere is dangerous', () {
      final r = links('<a href="https://evil.example/">https://paypal.com</a>');
      expect(r.level, TrustLevel.danger);
      expect(r.findings.single.kind, FindingKind.deceptiveLink);
    });

    test('Outlook Safe Links are looked through, not flagged', () {
      // Hotmail and Outlook.com rewrite every link like this.
      const safe =
          'https://nam12.safelinks.protection.outlook.com/?url=https%3A%2F%2Fhelp.uber.com%2Friders&data=05%7C01&reserved=0';
      final r = links('<a href="$safe">help.uber.com</a>');
      expect(r.level, TrustLevel.ok);
      expect(r.links, isEmpty);
    });

    test('a Safe Link to somewhere else than it shows is still flagged', () {
      const safe =
          'https://nam12.safelinks.protection.outlook.com/?url=https%3A%2F%2Fevil.example%2Flogin&data=05';
      final r = links('<a href="$safe">https://paypal.com</a>');
      expect(r.level, TrustLevel.danger);
      final link = r.link(Uri.parse(safe))!;
      expect(link.reasons.single, contains('goes to evil.example'));
    });

    test('Proofpoint, Google and Barracuda wrappers are looked through', () {
      for (final href in [
        'https://urldefense.proofpoint.com/v2/url?u=https-3A__www.uber.com_help&d=x',
        'https://urldefense.com/v3/__https://www.uber.com/help__;!!abc',
        'https://urldefense.com/v3/__https://www.uber.com/help?a=b__;!!abc',
        'https://www.google.com/url?q=https://www.uber.com/help&sa=D',
        'https://linkprotect.cudasvc.com/url?a=https%3a%2f%2fwww.uber.com%2fhelp&c=E',
      ]) {
        expect(
          links('<a href="$href">www.uber.com</a>').links,
          isEmpty,
          reason: href,
        );
      }
    });

    test('a lookalike of a wrapper host is not looked through', () {
      const fake =
          'https://safelinks.protection.outlook.com.evil.example/?url=https%3A%2F%2Fwww.uber.com';
      final r = links('<a href="$fake">www.uber.com</a>');
      expect(r.link(Uri.parse(fake)), isNotNull);
    });

    test('text split by styling is read as one', () {
      final r = links('<a href="https://evil.example/"><b>paypal</b>.com</a>');
      expect(r.level, TrustLevel.danger);
    });

    test('the same brand under another of its domains is fine', () {
      final r = links('<a href="https://www.paypal.me/x">paypal.com</a>');
      expect(r.links, isEmpty);
    });

    test('user-info tricks and numeric addresses', () {
      final r = links(
        '<a href="https://paypal.com@evil.example/">Sign in</a> '
        '<a href="http://192.168.0.1/login">Router</a>',
      );
      expect(r.level, TrustLevel.danger);
      expect(
        r.link(Uri.parse('https://paypal.com@evil.example/'))!.reasons.single,
        contains('opens evil.example'),
      );
      expect(
        r.link(Uri.parse('http://192.168.0.1/login'))!.level,
        TrustLevel.caution,
      );
    });

    test('broken percent-encoding in a link does not break the check', () {
      final r = links('<a href="https://ex%C3%28.example/">example.com</a>');
      expect(r.findings, isEmpty);
    });

    test('honest links raise nothing', () {
      final r = links(
        '<a href="https://shop.example/deals">Deals</a> '
        '<a href="https://www.example.com/">example.com</a> '
        '<a href="mailto:help@shop.example">help@other.example</a>',
      );
      expect(r.links, isEmpty);
      expect(r.findings, isEmpty);
    });

    String fillers(int count) => [
      for (var i = 0; i < count; i++)
        '<a href="https://news.example/$i">.</a> ',
    ].join();
    const bad = '<a href="https://evil.example/">https://paypal.com</a>';

    test('the last of 5,000 different links is still checked', () {
      final r = links('${fillers(4999)}$bad');
      expect(kinds(r), {FindingKind.deceptiveLink});
    });

    test('more links than can be checked are a caution', () {
      final r = links('${fillers(5000)}$bad');
      expect(kinds(r), {FindingKind.uncheckedLinks});
      expect(r.level, TrustLevel.caution);
    });

    test('a link repeated with the same text counts once', () {
      final r = links(
        '${'<a href="https://a.example/">a</a> '
                '<a href="https://b.example/">b</a> ' * 2600}$bad',
      );
      expect(kinds(r), {FindingKind.deceptiveLink});
    });

    test('invisible characters and slash lookalikes are read through', () {
      for (final text in [
        'https://www.paypal.com\u200b/signin',
        'https://www.paypal.com\u2060',
        '\u200bhttps://www.paypal.com',
        'https://www.pay\u00adpal.com',
        'https://www.paypal.com\u{e0041}',
        'https://www.paypal.com\u2215signin',
        'https://www.paypal.com\u2044signin',
        'https://www.paypal.com\uff0fsignin',
        'https:// www.paypal.com',
      ]) {
        final r = links('<a href="https://evil.example/">$text</a>');
        expect(r.level, TrustLevel.danger, reason: jsonEncode(text));
      }
    });
  });

  group('a very long sender name', () {
    Set<FindingKind> named(int padding) => kinds(
      checker.check(
        mail(
          'From: "${'x' * padding} a@paypal.com" <x@evil.example>\n'
          'To: me@home.example',
        ),
      ),
    );

    test('is matched on its first 300 characters', () {
      // 287 letters, a space and the 12 of the address make 300.
      expect(named(287), {FindingKind.addressInName});
      expect(named(300), isEmpty);
    });
  });
}
