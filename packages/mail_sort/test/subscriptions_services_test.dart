// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// One company's services told apart by the vectors of their sender name
// and subject, when no line or account number does: only when the groups
// are clearly apart, never a single service whose mail is only varied,
// and always after the line rule. Made-up mail only.

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:mail_embed/mail_embed.dart';
import 'package:mail_sort/mail_sort.dart';
import 'package:mail_store/mail_store.dart';
import 'package:test/test.dart';

import '../tool/mail_model/trainer.dart' show bundledEmbedder;

var _id = 0;

SubscriptionEmail _mail(
  String subject,
  DateTime at, {
  required String name,
  String company = 'telco.example',
  String text = '',
  Int8List? vector,
}) => SubscriptionEmail(
  messageId: MessageId(_id++),
  company: company,
  senderName: name,
  subject: subject,
  text: text,
  at: at,
  nameVector: vector,
);

DateTime _day(int month, int d) => DateTime.utc(2026, month, d);

/// A random direction with a little of [noise] each time.
Int8List _around(int seed, int noise) {
  final base = math.Random(seed);
  final jitter = math.Random(noise);
  return Int8List.fromList([
    for (var i = 0; i < 256; i++)
      (100 * (base.nextDouble() - 0.5) + 25 * (jitter.nextDouble() - 0.5))
          .round(),
  ]);
}

/// A postpaid bill (three months) and a prepaid brand's renewals (three
/// months) from one domain, naming no line or account.
List<SubscriptionEmail> _telco({
  Int8List? Function(String service, int month)? vector,
}) => [
  for (final (m, amount) in [(9, '48.20'), (10, '51.75'), (11, '46.10')])
    _mail(
      'Your ExampleTel bill is ready',
      _day(m, 3),
      name: 'ExampleTel',
      text: 'Your monthly bill is ready. Total due: \$$amount',
      vector: vector?.call('postpaid', m),
    ),
  for (final m in [9, 10, 11])
    _mail(
      'Your GoMobile plan has renewed',
      _day(m, 20),
      name: 'GoMobile',
      text: 'Your prepaid plan has renewed. Total \$15.00',
      vector: vector?.call('prepaid', m),
    ),
];

void main() {
  test('without vectors: one subscription, as before', () {
    final found = SubscriptionFinder.find(_telco(), now: _day(11, 25));
    expect(found.map((s) => s.company), ['telco.example']);
  });

  test('two clearly separate services: two subscriptions, the larger keeps '
      'the company\'s key', () {
    final mail = [
      ..._telco(
        vector: (service, m) =>
            _around(service == 'postpaid' ? 1 : 2, m + (service.length * 31)),
      ),
      // One more of the bill's, so it is the larger.
      _mail(
        'Your ExampleTel bill is ready',
        _day(8, 3),
        name: 'ExampleTel',
        text: 'Your monthly bill is ready. Total due: \$47.90',
        vector: _around(1, 99),
      ),
    ];
    expect(SubscriptionFinder.serviceCandidates(mail), {
      for (final e in mail) e.messageId,
    });
    final found = SubscriptionFinder.find(mail, now: _day(11, 25));
    expect(found.map((s) => s.company).toSet(), {
      'telco.example',
      'telco.example#s:gomobile',
    });
    final prepaid = found.firstWhere((s) => s.company != 'telco.example');
    expect(prepaid.biller, 'telco.example');
    expect(prepaid.line, isNull);
    expect(prepaid.name, 'GoMobile');
    expect(prepaid.amount, const Money(1500, r'$'));
    final postpaid = found.firstWhere((s) => s.company == 'telco.example');
    expect(postpaid.records, hasLength(4));
  });

  test('one service whose mail is only varied stays one', () {
    // Two sender names, but the vectors are not clearly apart.
    final found = SubscriptionFinder.find(
      _telco(vector: (service, m) => _around(1, m * 7 + service.length)),
      now: _day(11, 25),
    );
    expect(found.map((s) => s.company), ['telco.example']);
  });

  test('a line or account named: the line rule, not the vectors', () {
    final mail = [
      for (final m in [9, 10, 11])
        _mail(
          'Your ExampleTel bill is ready',
          _day(m, 3),
          name: 'ExampleTel',
          text: 'Your bill for account no. …7731 is ready. Total due: \$48.20',
          vector: _around(1, m),
        ),
      for (final m in [9, 10, 11])
        _mail(
          'Your GoMobile plan has renewed',
          _day(m, 20),
          name: 'GoMobile',
          text: 'Your plan has renewed. Total \$15.00',
          vector: _around(2, m),
        ),
    ];
    expect(SubscriptionFinder.serviceCandidates(mail), isEmpty);
    final found = SubscriptionFinder.find(mail, now: _day(11, 25));
    expect(
      found.map((s) => s.company).toSet(),
      isNot(contains(startsWith('telco.example#s:'))),
    );
  });

  test('one sender name: nothing to tell apart, no vectors wanted', () {
    final mail = [
      for (final m in [8, 9, 10, 11])
        _mail(
          'Your ExampleTel bill is ready',
          _day(m, 3),
          name: 'ExampleTel',
          text: 'Total due: \$40.00',
        ),
    ];
    expect(SubscriptionFinder.serviceCandidates(mail), isEmpty);
  });

  test('keys: a service\'s key names its company', () {
    expect(
      SubscriptionFinder.billerOfKey('telco.example#s:gomobile'),
      'telco.example',
    );
    expect(SubscriptionFinder.lineOfKey('telco.example#s:gomobile'), isNull);
    expect(
      SubscriptionFinder.billerOfKey('telco.example#4821'),
      'telco.example',
    );
  });

  group('with the bundled embedding', () {
    final embedder = bundledEmbedder();
    Int8List head(SubscriptionEmail e) =>
        embedder.embedHead(senderName: e.senderName, subject: e.subject);
    List<SubscriptionEmail> embedded(List<SubscriptionEmail> mail) => [
      for (final e in mail) e.withNameVector(head(e)),
    ];

    test('a postpaid bill and a prepaid brand are told apart', () {
      final mail = embedded([
        for (final (m, amount) in [
          (8, '47.90'),
          (9, '48.20'),
          (10, '51.75'),
          (11, '46.10'),
        ])
          _mail(
            'Your ExampleTel bill for ${['August', 'September', 'October', 'November'][m - 8]} is ready',
            _day(m, 3),
            name: 'ExampleTel',
            text: 'Your monthly bill is ready. Total due: \$$amount',
          ),
        for (final (m, subject) in [
          (9, 'Top-up successful: \$15.00 added'),
          (10, 'Your GoMobile 30-day pass has renewed'),
          (11, 'GoMobile: data pass renewed, receipt inside'),
        ])
          _mail(
            subject,
            _day(m, 20),
            name: 'GoMobile',
            text: 'Your prepaid plan has renewed. Total \$15.00',
          ),
      ]);
      final found = SubscriptionFinder.find(mail, now: _day(11, 25));
      expect(found.map((s) => s.company).toSet(), {
        'telco.example',
        'telco.example#s:gomobile',
      });
    });

    test('one streaming service writing under two names stays one', () {
      final mail = embedded([
        for (final m in [8, 9, 10])
          _mail(
            'Your Streamly receipt',
            _day(m, 5),
            name: 'Streamly',
            company: 'streamly.example',
            text: 'Thanks for your payment. Streamly Premium: \$12.99/month.',
          ),
        for (final m in [9, 11])
          _mail(
            'Your Streamly Premium membership has renewed',
            _day(m, 6),
            name: 'Streamly Premium',
            company: 'streamly.example',
            text: 'Your subscription renewed. \$12.99/month.',
          ),
      ]);
      final found = SubscriptionFinder.find(mail, now: _day(11, 25));
      expect(found.map((s) => s.company), ['streamly.example']);
    });
  });
}
