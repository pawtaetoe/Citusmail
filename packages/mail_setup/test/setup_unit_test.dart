// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:typed_data';

import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_setup/mail_setup.dart';
import 'package:test/test.dart';

/// What cPanel served for foglane.cc (over plain HTTP only).
const cpanelXml = '''<?xml version="1.0"?>
<clientConfig version="1.1">
    <emailProvider id="foglane.cc">
        <domain>foglane.cc</domain>
        <displayName>me@foglane.cc</displayName>
        <incomingServer type="imap">
            <hostname>foglane.cc</hostname>
            <port>993</port>
            <socketType>SSL</socketType>
            <authentication>password-cleartext</authentication>
            <username>me@foglane.cc</username>
        </incomingServer>
        <outgoingServer type="smtp">
            <hostname>foglane.cc</hostname>
            <port>465</port>
            <socketType>SSL</socketType>
            <authentication>password-cleartext</authentication>
            <username>me@foglane.cc</username>
        </outgoingServer>
    </emailProvider>
</clientConfig>''';

/// What a hosted Exchange answers to the Outlook Autodiscover request.
const autodiscoverXml = '''<?xml version="1.0" encoding="utf-8"?>
<Autodiscover xmlns="http://schemas.microsoft.com/exchange/autodiscover/responseschema/2006">
  <Response xmlns="http://schemas.microsoft.com/exchange/autodiscover/outlook/responseschema/2006a">
    <User>
      <DisplayName>Ana</DisplayName>
    </User>
    <Account>
      <AccountType>email</AccountType>
      <Action>settings</Action>
      <Protocol>
        <Type>EXCH</Type>
        <Server>exchange.corp.example</Server>
      </Protocol>
      <Protocol>
        <Type>IMAP</Type>
        <Server>mail.corp.example</Server>
        <Port>993</Port>
        <LoginName>corp\\ana</LoginName>
        <DomainRequired>off</DomainRequired>
        <SPA>off</SPA>
        <SSL>on</SSL>
        <AuthRequired>on</AuthRequired>
      </Protocol>
      <Protocol>
        <Type>SMTP</Type>
        <Server>mail.corp.example</Server>
        <Port>587</Port>
        <LoginName>corp\\ana</LoginName>
        <SSL>on</SSL>
        <Encryption>TLS</Encryption>
        <AuthRequired>on</AuthRequired>
      </Protocol>
    </Account>
  </Response>
</Autodiscover>''';

String providerXml({
  String imapSocket = 'STARTTLS',
  String auth = 'password-cleartext',
  String extra = '',
}) =>
    '''
<clientConfig version="1.1"><emailProvider id="x">
  <incomingServer type="pop3"><hostname>pop.%EMAILDOMAIN%</hostname><port>995</port><socketType>SSL</socketType></incomingServer>
  <incomingServer type="imap"><hostname>imap.%EMAILDOMAIN%</hostname><port>143</port><socketType>$imapSocket</socketType><authentication>$auth</authentication><username>%EMAILLOCALPART%</username></incomingServer>
  $extra
  <outgoingServer type="smtp"><hostname>smtp.%EMAILDOMAIN%</hostname><port>587</port><socketType>STARTTLS</socketType><authentication>$auth</authentication></outgoingServer>
</emailProvider></clientConfig>''';

void main() {
  group('MiniXml', () {
    const xml = MiniXml();

    test('elements, attributes, entities, CDATA and comments', () {
      final root = xml.parse(
        '<?xml version="1.0"?><!-- c --><a x="1 &amp; 2"><b>t&lt;&#65;&#x42;</b><![CDATA[<raw>]]><c/></a>',
      );
      expect(root.name, 'a');
      expect(root.attributes['x'], '1 & 2');
      expect(root.childText('b'), 't<AB');
      expect(root.text, '<raw>');
      expect(root.first('c'), isNotNull);
    });

    test('refuses DOCTYPE, so no XXE and no entity expansion attacks', () {
      const xxe =
          '<?xml version="1.0"?><!DOCTYPE a [<!ENTITY x SYSTEM "file:///etc/passwd">]><a>&x;</a>';
      const laughs =
          '<!DOCTYPE a [<!ENTITY l "lol"><!ENTITY l2 "&l;&l;&l;&l;">]><a>&l2;</a>';
      expect(() => xml.parse(xxe), throwsFormatException);
      expect(() => xml.parse(laughs), throwsFormatException);
      expect(() => xml.parse('<a>&undefined;</a>'), throwsFormatException);
    });

    test('rejects malformed and oversized documents', () {
      for (final bad in [
        '',
        '<a>',
        '<a></b>',
        '<a/><b/>',
        'text<a/>',
        '<a x="1></a>',
        '<a>&</a>',
        '<1a/>',
      ]) {
        expect(() => xml.parse(bad), throwsFormatException, reason: bad);
      }
      expect(
        () => xml.parse('${'<a>' * 100}${'</a>' * 100}'),
        throwsFormatException,
      );
      expect(
        () => const MiniXml(maxLength: 100).parse('<a>${'x' * 200}</a>'),
        throwsFormatException,
      );
      expect(
        () => const MiniXml(maxElements: 10).parse('<a>${'<b/>' * 20}</a>'),
        throwsFormatException,
      );
    });
  });

  group('AutoconfigParser', () {
    const parser = AutoconfigParser();

    test('the real cPanel file for foglane.cc', () {
      final (s, problem) = parser.parse(
        cpanelXml,
        'me@foglane.cc',
        DiscoverySource.httpAutoconfig,
      );
      expect(problem, isNull);
      expect(
        s!.imap,
        const ServerCandidate(
          'foglane.cc',
          993,
          ConnectionSecurity.implicitTls,
        ),
      );
      expect(
        s.smtp,
        const ServerCandidate(
          'foglane.cc',
          465,
          ConnectionSecurity.implicitTls,
        ),
      );
      expect(s.username, 'me@foglane.cc');
      expect(s.warnings, [
        SetupWarning.unauthenticatedSource,
      ], reason: 'came over HTTP; servers are inside the domain');
    });

    test('placeholders, POP3 ignored, implicit TLS preferred', () {
      final xml = providerXml(
        extra: '<incomingServer type="imap"><hostname>secure.%EMAILDOMAIN%</hostname><port>993</port><socketType>SSL</socketType></incomingServer>',
      );
      final (s, _) = parser.parse(
        xml,
        'ana@x.example',
        DiscoverySource.httpsAutoconfig,
      );
      expect(
        s!.imap,
        const ServerCandidate(
          'secure.x.example',
          993,
          ConnectionSecurity.implicitTls,
        ),
      );
      expect(s.smtp.security, ConnectionSecurity.startTls);
      expect(
        s.username,
        'ana@x.example',
        reason: 'username of the chosen server (default: the address)',
      );
      expect(s.warnings, isEmpty);
    });

    test('plain-text servers are never used', () {
      final (s, problem) = parser.parse(
        providerXml(imapSocket: 'plain'),
        'ana@x.example',
        DiscoverySource.httpsAutoconfig,
      );
      expect(s, isNull);
      expect(problem, AutoconfigProblem.noSecureServers);
    });

    test('OAuth2-only providers are reported as such', () {
      final (s, problem) = parser.parse(
        providerXml(auth: 'OAuth2'),
        'ana@x.example',
        DiscoverySource.mozillaDatabase,
      );
      expect(s, isNull);
      expect(problem, AutoconfigProblem.oauthOnly);
    });

    test('invalid files are rejected', () {
      for (final bad in ['<html>404</html>', 'not xml', '<clientConfig/>']) {
        expect(
          parser.parse(bad, 'a@x.example', DiscoverySource.httpsAutoconfig).$2,
          AutoconfigProblem.invalid,
        );
      }
      final badHost = cpanelXml.replaceAll(
        '<hostname>foglane.cc</hostname>',
        '<hostname>evil host</hostname>',
      );
      expect(
        parser
            .parse(badHost, 'me@foglane.cc', DiscoverySource.httpAutoconfig)
            .$1,
        isNull,
      );
    });

    test('servers outside the domain are flagged', () {
      final (s, _) = parser.parse(
        providerXml(),
        'ana@other.example'.replaceAll('other', 'x'),
        DiscoverySource.httpAutoconfig,
      );
      expect(s!.warnings, isNot(contains(SetupWarning.serverOutsideDomain)));
      final outside = cpanelXml.replaceAll(
        '<hostname>foglane.cc</hostname>',
        '<hostname>attacker.example</hostname>',
      );
      expect(
        parser
            .parse(outside, 'me@foglane.cc', DiscoverySource.httpAutoconfig)
            .$1!
            .warnings,
        containsAll([
          SetupWarning.unauthenticatedSource,
          SetupWarning.serverOutsideDomain,
        ]),
      );
      expect(
        DiscoveredSettings.isWithinDomain('mail.foglane.cc', 'foglane.cc'),
        isTrue,
      );
      expect(
        DiscoveredSettings.isWithinDomain('notfoglane.cc', 'foglane.cc'),
        isFalse,
      );
    });
  });

  group('AutodiscoverParser', () {
    const parser = AutodiscoverParser();

    test('reads the IMAP and SMTP protocols, ignores Exchange\'s own', () {
      final s = parser.parse(autodiscoverXml, 'ana@corp.example')!;
      expect(s.imap.host, 'mail.corp.example');
      expect(s.imap.port, 993);
      expect(s.imap.security, ConnectionSecurity.implicitTls);
      expect(s.smtp.port, 587);
      expect(s.smtp.security, ConnectionSecurity.startTls);
      expect(s.username, 'corp\\ana');
      expect(s.source, DiscoverySource.autodiscover);
    });

    test('plain-text protocols, redirects and errors give nothing', () {
      expect(
        parser.parse(
          autodiscoverXml.replaceAll('<SSL>on</SSL>', '<SSL>off</SSL>'),
          'ana@corp.example',
        ),
        isNull,
        reason: 'SMTP keeps Encryption TLS, but IMAP is plain',
      );
      expect(
        parser.parse(
          autodiscoverXml.replaceAll(
            '<Action>settings</Action>',
            '<Action>redirectAddr</Action><RedirectAddr>ana@other.example</RedirectAddr>',
          ),
          'ana@corp.example',
        ),
        isNull,
      );
      expect(
        parser.parse(
          '<Autodiscover><Response><Error><ErrorCode>600</ErrorCode>'
              '<Message>Invalid Request</Message></Error></Response></Autodiscover>',
          'ana@corp.example',
        ),
        isNull,
      );
      expect(parser.parse('not xml <', 'ana@corp.example'), isNull);
      expect(parser.parse('<html></html>', 'ana@corp.example'), isNull);
    });

    test('server names that are not host names give nothing', () {
      for (final bad in ['mail', 'evil host', 'mail-.corp.example']) {
        expect(
          parser.parse(
            autodiscoverXml.replaceAll('mail.corp.example', bad),
            'ana@corp.example',
          ),
          isNull,
          reason: bad,
        );
      }
    });

    test('the request names the address and the Outlook schema only', () {
      final request = AutodiscoverParser.request('a&b@corp.example');
      expect(
        request,
        contains('<EMailAddress>a&amp;b@corp.example</EMailAddress>'),
      );
      expect(request, contains(AutodiscoverParser.responseSchema));
      expect(request, isNot(contains('mobilesync')));
    });
  });

  group('DnsMessage', () {
    Uint8List answer({
      int id = 0x1234,
      int flags = 0x8180,
      int answers = 1,
      List<int>? rdata,
    }) {
      final name = [
        6,
        ...'_imaps'.codeUnits,
        4,
        ...'_tcp'.codeUnits,
        7,
        ...'example'.codeUnits,
        3,
        ...'com'.codeUnits,
        0,
      ];
      final target =
          rdata ??
          [
            0,
            10,
            0,
            5,
            0x03,
            0xE1,
            4,
            ...'mail'.codeUnits,
            0xC0,
            24,
          ]; // pointer to "example.com": header 12 + "_imaps" 7 + "_tcp" 5
      return Uint8List.fromList([
        id >> 8,
        id & 0xFF,
        flags >> 8,
        flags & 0xFF,
        0,
        1,
        0,
        answers,
        0,
        0,
        0,
        0,
        ...name,
        0,
        33,
        0,
        1,
        if (answers > 0) ...[
          0xC0,
          12,
          0,
          33,
          0,
          1,
          0,
          0,
          0,
          60,
          0,
          target.length,
          ...target,
        ],
      ]);
    }

    test('encodes a query', () {
      final q = DnsMessage.query(0xABCD, '_imaps._tcp.example.com', 33);
      expect(q.sublist(0, 2), [0xAB, 0xCD]);
      expect(q.sublist(q.length - 4), [0, 33, 0, 1]);
      expect(
        () => DnsMessage.query(1, 'bad name!.com', 33),
        throwsArgumentError,
      );
    });

    test('parses an SRV answer with name compression', () {
      final records = DnsMessage.parseSrvAnswer(
        answer(),
        0x1234,
        '_imaps._tcp.example.com',
      );
      expect(records.single.target, 'mail.example.com');
      expect(records.single.port, 993);
      expect(records.single.priority, 10);
    });

    test(
      'NXDOMAIN is no records; mismatched or malformed replies are rejected',
      () {
        expect(
          DnsMessage.parseSrvAnswer(
            answer(flags: 0x8183, answers: 0),
            0x1234,
            '_imaps._tcp.example.com',
          ),
          isEmpty,
        );
        expect(
          () => DnsMessage.parseSrvAnswer(
            answer(),
            0x9999,
            '_imaps._tcp.example.com',
          ),
          throwsFormatException,
        );
        expect(
          () => DnsMessage.parseSrvAnswer(
            answer(),
            0x1234,
            '_imaps._tcp.other.com',
          ),
          throwsFormatException,
        );
        expect(
          () => DnsMessage.parseSrvAnswer(
            answer(flags: 0x0100),
            0x1234,
            '_imaps._tcp.example.com',
          ),
          throwsFormatException,
        );
        expect(
          () => DnsMessage.parseSrvAnswer(Uint8List(5), 0, 'x'),
          throwsFormatException,
        );
        final loop = answer(rdata: [0, 1, 0, 1, 0x03, 0xE1, 0xC0, 50]);
        loop[50] = 0xC0;
        loop[51] = 50; // pointer to itself
        expect(
          () => DnsMessage.parseSrvAnswer(
            loop,
            0x1234,
            '_imaps._tcp.example.com',
          ),
          throwsFormatException,
        );
      },
    );
  });

  group('AccountDiscovery', () {
    test(
      'tries sources in order; the address goes only to the domain',
      () async {
        final fetcher = _FakeFetcher({
          'http://autoconfig.foglane.cc/mail/config-v1.1.xml': cpanelXml,
        });
        final prober = _FakeProber(available: {'foglane.cc'});
        final steps = <DiscoveryStep>[];
        final result =
            await AccountDiscovery(
              fetcher: fetcher,
              srv: const NoSrvResolver(),
              prober: prober,
            ).discover(
              'me@foglane.cc',
              askMozillaConsent: (d) async => true,
              onStep: steps.add,
            );
        expect(result.settings!.source, DiscoverySource.httpAutoconfig);
        expect(result.settings!.imap.host, 'foglane.cc');
        expect(steps, [
          DiscoveryStep.providerFileSecure,
          DiscoveryStep.dnsRecords,
          DiscoveryStep.mozillaDatabase,
          DiscoveryStep.providerFileUnencrypted,
        ]);
        expect(fetcher.requested.map((u) => u.toString()), [
          'https://autoconfig.foglane.cc/mail/config-v1.1.xml?emailaddress=me%40foglane.cc',
          'https://foglane.cc/.well-known/autoconfig/mail/config-v1.1.xml',
          'https://autoconfig.thunderbird.net/v1.1/foglane.cc',
          'http://autoconfig.foglane.cc/mail/config-v1.1.xml',
        ]);
        // The address only over HTTPS, and only to the domain itself.
        for (final uri in fetcher.requested) {
          final carriesAddress = uri.toString().contains('me%40foglane.cc');
          if (uri.host.endsWith('foglane.cc') && uri.scheme == 'https') {
            continue;
          }
          expect(carriesAddress, isFalse, reason: uri.toString());
          expect(uri.query, isEmpty, reason: uri.toString());
        }
        expect(fetcher.posted, isEmpty, reason: 'Autodiscover comes last');
      },
    );

    test('the whole order, when nothing answers', () async {
      final fetcher = _FakeFetcher({});
      final steps = <DiscoveryStep>[];
      final result =
          await AccountDiscovery(
            fetcher: fetcher,
            srv: const NoSrvResolver(),
            mx: _FakeMx({
              'shop.co.uk': [const MxRecord(10, 'mx1.privateemail.example.')],
            }),
            prober: _FakeProber(),
          ).discover(
            'me@shop.co.uk',
            askMozillaConsent: (d) async => true,
            onStep: steps.add,
          );
      expect(result.settings, isNull);
      expect(steps, [
        DiscoveryStep.providerFileSecure,
        DiscoveryStep.dnsRecords,
        DiscoveryStep.mozillaDatabase,
        DiscoveryStep.mailHostProviderFile,
        DiscoveryStep.mozillaDatabase,
        DiscoveryStep.providerFileUnencrypted,
        DiscoveryStep.dnsService,
        DiscoveryStep.probing,
        DiscoveryStep.autodiscover,
      ]);
      expect(fetcher.requested.map((u) => u.toString()), [
        'https://autoconfig.shop.co.uk/mail/config-v1.1.xml?emailaddress=me%40shop.co.uk',
        'https://shop.co.uk/.well-known/autoconfig/mail/config-v1.1.xml',
        'https://autoconfig.thunderbird.net/v1.1/shop.co.uk',
        'https://autoconfig.privateemail.example/mail/config-v1.1.xml?emailaddress=me%40shop.co.uk',
        'https://privateemail.example/.well-known/autoconfig/mail/config-v1.1.xml',
        'https://autoconfig.thunderbird.net/v1.1/privateemail.example',
        'http://autoconfig.shop.co.uk/mail/config-v1.1.xml',
      ]);
      expect(fetcher.posted.map((p) => p.$1.toString()), [
        'https://autodiscover.shop.co.uk/autodiscover/autodiscover.xml',
        'https://shop.co.uk/autodiscover/autodiscover.xml',
      ]);
      // The address went only to the domain and its mail host, over HTTPS.
      final allowed = {'shop.co.uk', 'privateemail.example'};
      for (final uri in [
        ...fetcher.requested,
        for (final p in fetcher.posted) p.$1,
      ]) {
        final text = uri.toString();
        final base = uri.host.split('.').length > 2
            ? uri.host.substring(uri.host.indexOf('.') + 1)
            : uri.host;
        if (text.contains('me%40') || text.contains('me@')) {
          expect(uri.scheme, 'https', reason: text);
          expect(allowed, contains(base), reason: text);
        }
      }
      for (final (uri, body) in fetcher.posted) {
        expect(body, contains('<EMailAddress>me@shop.co.uk</EMailAddress>'));
        expect(uri.scheme, 'https');
      }
    });

    test('a custom domain is answered by its mail host\'s settings', () async {
      // shop.co.uk is hosted at privateemail.example: its MX says so, and
      // the hoster's settings file (fetched for the hoster's base domain)
      // names the hoster's servers, which are then not "outside".
      final hosterXml = providerXml().replaceAll(
        '%EMAILDOMAIN%',
        'privateemail.example',
      );
      final fetcher = _FakeFetcher({
        'https://autoconfig.privateemail.example/mail/config-v1.1.xml?emailaddress=me%40shop.co.uk':
            hosterXml,
      });
      final result = await AccountDiscovery(
        fetcher: fetcher,
        srv: const NoSrvResolver(),
        mx: _FakeMx({
          'shop.co.uk': [
            const MxRecord(20, 'mx2.privateemail.example.'),
            const MxRecord(10, 'mx1.privateemail.example.'),
          ],
        }),
        prober: _FakeProber(),
      ).discover('me@shop.co.uk');
      final s = result.settings!;
      expect(s.source, DiscoverySource.httpsAutoconfig);
      expect(s.imap.host, 'imap.privateemail.example');
      expect(s.smtp.host, 'smtp.privateemail.example');
      expect(s.mailHostDomain, 'privateemail.example');
      // DNS isn't authenticated: a forged MX could name any host.
      expect(s.warnings, [SetupWarning.unauthenticatedSource]);
      expect(s.needsConfirmation, isTrue);
    });

    test('the mail host\'s base domain follows the public suffix list', () {
      expect(
        AccountDiscovery.mailHostDomain('shop.co.uk', [
          const MxRecord(10, 'mx.mailhost.co.uk.'),
        ]),
        'mailhost.co.uk',
        reason: 'co.uk is a suffix, not a domain',
      );
      expect(
        AccountDiscovery.mailHostDomain('shop.co.uk', [
          const MxRecord(10, 'mail.shop.co.uk'),
        ]),
        isNull,
        reason: 'handled within the domain itself',
      );
      expect(
        AccountDiscovery.mailHostDomain('x.example', [
          const MxRecord(10, 'MX1.PrivateEmail.Example.'),
        ]),
        'privateemail.example',
      );
      expect(AccountDiscovery.mailHostDomain('x.example', const []), isNull);
    });

    test('Mozilla is asked once, and only with consent', () async {
      final fetcher = _FakeFetcher({
        'https://autoconfig.thunderbird.net/v1.1/privateemail.example':
            providerXml().replaceAll('%EMAILDOMAIN%', 'privateemail.example'),
      });
      final mx = _FakeMx({
        'shop.co.uk': [const MxRecord(10, 'mx1.privateemail.example.')],
      });
      var asked = 0;
      final declined =
          await AccountDiscovery(
            fetcher: fetcher,
            srv: const NoSrvResolver(),
            mx: mx,
            prober: _FakeProber(),
          ).discover(
            'me@shop.co.uk',
            askMozillaConsent: (d) async {
              asked++;
              return false;
            },
          );
      expect(declined.settings, isNull);
      expect(asked, 1, reason: 'not asked again for the mail host');
      expect(
        fetcher.requested.any((u) => u.host == 'autoconfig.thunderbird.net'),
        isFalse,
      );

      fetcher.requested.clear();
      String? askedFor;
      final allowed =
          await AccountDiscovery(
            fetcher: fetcher,
            srv: const NoSrvResolver(),
            mx: mx,
            prober: _FakeProber(),
          ).discover(
            'me@shop.co.uk',
            askMozillaConsent: (d) async {
              askedFor = d;
              return true;
            },
          );
      expect(askedFor, 'shop.co.uk');
      expect(allowed.settings!.source, DiscoverySource.mozillaDatabase);
      expect(allowed.settings!.imap.host, 'imap.privateemail.example');
      expect(allowed.settings!.warnings, isEmpty);
      // Mozilla saw the domains only.
      for (final uri in fetcher.requested.where(
        (u) => u.host == 'autoconfig.thunderbird.net',
      )) {
        expect(uri.query, isEmpty);
        expect(uri.path, isNot(contains('@')));
      }
    });

    test(
      'Autodiscover from the domain\'s own server, as a last resort',
      () async {
        final fetcher = _FakeFetcher(
          {},
          answers: {
            'https://autodiscover.corp.example/autodiscover/autodiscover.xml':
                autodiscoverXml,
          },
        );
        final steps = <DiscoveryStep>[];
        final result = await AccountDiscovery(
          fetcher: fetcher,
          srv: const NoSrvResolver(),
          prober: _FakeProber(),
        ).discover('ana@corp.example', onStep: steps.add);
        final s = result.settings!;
        expect(s.source, DiscoverySource.autodiscover);
        expect(
          s.imap,
          const ServerCandidate(
            'mail.corp.example',
            993,
            ConnectionSecurity.implicitTls,
          ),
        );
        expect(
          s.smtp,
          const ServerCandidate(
            'mail.corp.example',
            587,
            ConnectionSecurity.startTls,
          ),
        );
        expect(s.username, 'corp\\ana');
        expect(s.needsConfirmation, isFalse);
        expect(steps.last, DiscoveryStep.autodiscover);
        expect(fetcher.posted.single.$1.host, 'autodiscover.corp.example');
        expect(
          fetcher.posted.single.$2,
          contains('<EMailAddress>ana@corp.example</EMailAddress>'),
        );
        expect(
          fetcher.posted.any((p) => p.$1.host.endsWith('outlook.com')),
          isFalse,
          reason: 'never Microsoft\'s central service',
        );
      },
    );

    test('HTTPS settings win and need no confirmation', () async {
      final fetcher = _FakeFetcher({
        'https://autoconfig.x.example/mail/config-v1.1.xml?emailaddress=ana%40x.example':
            providerXml(),
      });
      final result = await AccountDiscovery(
        fetcher: fetcher,
        srv: const NoSrvResolver(),
        prober: _FakeProber(),
      ).discover('ana@x.example');
      expect(result.settings!.source, DiscoverySource.httpsAutoconfig);
      expect(result.settings!.needsConfirmation, isFalse);
    });

    test('unencrypted settings are only used if their servers have valid certificates', () async {
      final fetcher = _FakeFetcher({
        'http://autoconfig.foglane.cc/mail/config-v1.1.xml': cpanelXml,
      });
      final result = await AccountDiscovery(
        fetcher: fetcher,
        srv: const NoSrvResolver(),
        prober: _FakeProber(available: {'mail.foglane.cc'}),
      ).discover('me@foglane.cc');
      expect(
        result.settings!.source,
        DiscoverySource.probed,
        reason: 'HTTP answer failed the TLS check, probing found another',
      );
      expect(result.settings!.imap.host, 'mail.foglane.cc');
    });

    test(
      'unencrypted settings may only name the domain\'s own servers',
      () async {
        // Someone on the network answers the plain-HTTP request with a file
        // naming their own server (with a valid certificate of its own).
        final hijacked = cpanelXml.replaceAll(
          '<hostname>foglane.cc</hostname>',
          '<hostname>imap.attacker.example</hostname>',
        );
        final fetcher = _FakeFetcher({
          'http://autoconfig.foglane.cc/mail/config-v1.1.xml': hijacked,
        });
        final result = await AccountDiscovery(
          fetcher: fetcher,
          srv: const NoSrvResolver(),
          mx: _FakeMx({
            'foglane.cc': [const MxRecord(10, 'mail.foglane.cc.')],
          }),
          prober: _FakeProber(
            available: {'imap.attacker.example', 'mail.foglane.cc'},
          ),
        ).discover('me@foglane.cc');
        expect(
          result.settings!.source,
          DiscoverySource.probed,
          reason: 'the file was thrown away; probing found the real server',
        );
        expect(result.settings!.imap.host, 'mail.foglane.cc');
      },
    );

    test('unencrypted settings may name the servers of the MX host', () async {
      // A custom domain hosted elsewhere: the MX points to the hoster,
      // and the hoster's file names its own servers.
      final hosted = cpanelXml
          .replaceAll(
            '<hostname>foglane.cc</hostname>',
            '<hostname>mail.privateemail.example</hostname>',
          )
          .replaceAll('foglane.cc', 'shop.co.uk');
      final result = await AccountDiscovery(
        fetcher: _FakeFetcher({
          'http://autoconfig.shop.co.uk/mail/config-v1.1.xml': hosted,
        }),
        srv: const NoSrvResolver(),
        mx: _FakeMx({
          'shop.co.uk': [const MxRecord(10, 'mx1.privateemail.example.')],
        }),
        prober: _FakeProber(available: {'mail.privateemail.example'}),
      ).discover('me@shop.co.uk');
      expect(result.settings!.source, DiscoverySource.httpAutoconfig);
      expect(result.settings!.imap.host, 'mail.privateemail.example');
    });

    test('servesDomain uses registrable domains (public suffix list)', () {
      DiscoveredSettings settings(String imap, String smtp) =>
          DiscoveredSettings(
            email: 'me@shop.co.uk',
            imap: ServerCandidate(imap, 993, ConnectionSecurity.implicitTls),
            smtp: ServerCandidate(smtp, 465, ConnectionSecurity.implicitTls),
            username: 'me@shop.co.uk',
            source: DiscoverySource.httpAutoconfig,
          );
      const noMx = <MxRecord>[];
      expect(
        AccountDiscovery.servesDomain(
          settings('imap.shop.co.uk', 'shop.co.uk'),
          'shop.co.uk',
          noMx,
        ),
        isTrue,
      );
      expect(
        AccountDiscovery.servesDomain(
          settings('imap.shop.co.uk', 'smtp.other.co.uk'),
          'shop.co.uk',
          noMx,
        ),
        isFalse,
        reason: 'co.uk is a public suffix, not a shared domain',
      );
      expect(
        AccountDiscovery.servesDomain(
          settings('imap.hoster.example', 'smtp.hoster.example'),
          'shop.co.uk',
          [const MxRecord(10, 'mx.hoster.example')],
        ),
        isTrue,
      );
      expect(
        AccountDiscovery.servesDomain(
          settings('imap.hoster.example', 'smtp.hoster.example'),
          'shop.co.uk',
          noMx,
        ),
        isFalse,
      );
      expect(
        AccountDiscovery.servesDomain(
          settings('10.0.0.5', 'shop.co.uk'),
          'shop.co.uk',
          noMx,
        ),
        isFalse,
      );
    });

    test('a provider that only takes OAuth2 is reported', () async {
      final result = await AccountDiscovery(
        fetcher: _FakeFetcher({
          'https://x.example/.well-known/autoconfig/mail/config-v1.1.xml':
              providerXml(auth: 'OAuth2'),
        }),
        srv: const NoSrvResolver(),
        prober: _FakeProber(),
      ).discover('ana@x.example');
      expect(result.settings, isNull);
      expect(result.oauthOnly, isTrue);
    });

    test('SRV records answer before probing', () async {
      final steps = <DiscoveryStep>[];
      final result = await AccountDiscovery(
        fetcher: _FakeFetcher({}),
        srv: _FakeSrv({
          '_imaps._tcp.x.example': const SrvRecord(0, 0, 993, 'mail.x.example'),
          '_submission._tcp.x.example': const SrvRecord(
            0,
            0,
            587,
            'mail.x.example',
          ),
        }),
        mx: _FakeMx(const {}),
        prober: _FakeProber(
          available: {'mail.x.example'},
          securities: ConnectionSecurity.values.toSet(),
        ),
      ).discover('ana@x.example', onStep: steps.add);
      expect(result.settings!.source, DiscoverySource.dnsSrv);
      expect(result.settings!.smtp.security, ConnectionSecurity.startTls);
      expect(steps.last, DiscoveryStep.dnsService);
    });

    test('rejects addresses it cannot handle', () {
      final discovery = AccountDiscovery(
        fetcher: _FakeFetcher({}),
        srv: const NoSrvResolver(),
        prober: _FakeProber(),
      );
      for (final bad in ['nope', 'a@b', 'a@exa mple.com', 'a@café.example']) {
        expect(() => discovery.discover(bad), throwsArgumentError, reason: bad);
        expect(AccountDiscovery.supportsAddress(bad), isFalse, reason: bad);
      }
      expect(AccountDiscovery.supportsAddress(' me@example.com '), isTrue);
      expect(AccountDiscovery.supportsAddress('me@mail.example.co.uk'), isTrue);
    });
  });

  test(
    'VerificationResult suggests a concrete certificate name, never a wildcard',
    () {
      VerificationResult mismatch(String cn) => VerificationResult.failure(
        ServerRole.imap,
        VerificationProblem.certificate,
        'x',
        tlsFailure: TlsFailure.hostnameMismatch,
        certificate: RejectedCertificate(
          subject: '/CN=$cn',
          issuer: '',
          validFrom: DateTime(2026),
          validUntil: DateTime(2027),
        ),
      );
      expect(
        mismatch('business905.web-hosting.com').suggestedHost,
        'business905.web-hosting.com',
      );
      expect(mismatch('*.web-hosting.com').suggestedHost, isNull);
    },
  );
}

final class _FakeFetcher implements SettingsFetcher {
  _FakeFetcher(this.files, {this.answers = const {}});

  /// Files by URL (the URL as requested, query included).
  final Map<String, String> files;

  /// Answers to POSTs by URL.
  final Map<String, String> answers;
  final requested = <Uri>[];
  final posted = <(Uri, String)>[];

  @override
  Future<String?> fetch(Uri uri) async {
    requested.add(uri);
    return files[uri.toString()];
  }

  @override
  Future<String?> post(Uri uri, String body) async {
    posted.add((uri, body));
    return answers[uri.toString()];
  }
}

final class _FakeMx implements MxResolver {
  _FakeMx(this.records);

  final Map<String, List<MxRecord>> records;

  @override
  Future<List<MxRecord>> lookupMx(String domain) async =>
      records[domain] ?? const [];
}

final class _FakeProber implements ServerAvailability {
  _FakeProber({
    this.available = const {},
    this.securities = const {ConnectionSecurity.implicitTls},
  });

  final Set<String> available;
  final Set<ConnectionSecurity> securities;

  @override
  Future<bool> imapAvailable(ServerCandidate c) async =>
      available.contains(c.host) && securities.contains(c.security);

  @override
  Future<bool> smtpAvailable(ServerCandidate c) async =>
      available.contains(c.host) && securities.contains(c.security);
}

final class _FakeSrv implements SrvResolver {
  _FakeSrv(this.records);

  final Map<String, SrvRecord> records;

  @override
  Future<List<SrvRecord>> lookup(String name) async => [?records[name]];
}
