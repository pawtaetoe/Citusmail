// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// The Subscriptions page tells one company's services apart by their
// sender names and subjects (the embedding, in the store reader's
// isolate), when no line or account number does; without the embedding
// (inline, on the UI isolate) the company's mail stays together.

import 'dart:io';

import 'package:citusmail/src/features/found/state/subscriptions_model.dart';
import 'package:citusmail/src/services/embedding_model.dart';
import 'package:citusmail/src/services/store_reader.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_embed/mail_embed.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_sort/mail_sort.dart';
import 'package:mail_store/mail_store.dart';

import 'support/test_app.dart';

final _now = DateTime.utc(2026, 11, 25);

EmbeddingBytes _model() =>
    () => EmbeddingModel.bytes(file: 'assets/models/mail-embed-54k-256d.bin');

StoreTask<List<String>> _companies(DateTime now) =>
    (store) async => [
      for (final s in (await findSubscriptions(
        store,
        now,
        monthlyRenewals: true,
      )).all)
        s.company,
    ];

void main() {
  late TestApp app;
  setUp(() async {
    app = await TestApp.create(readsInIsolate: true, embeddingModel: _model());
    final inbox = app.store.mailboxes.inbox(
      app.store.accounts.all().single.id,
    )!;
    var uid = 700;
    MessageSummary mail(
      String name,
      String subject,
      DateTime at,
      String text,
    ) => MessageSummary(
      uid: uid++,
      receivedAt: at,
      subject: subject,
      from: MailAddress(
        displayName: name,
        localPart: 'billing',
        domain: 'telco.example',
      ),
      snippet: text,
    );
    app.store.messages.upsertSummaries(inbox.id, [
      for (final (m, amount) in [
        (8, '47.90'),
        (9, '48.20'),
        (10, '51.75'),
        (11, '46.10'),
      ])
        mail(
          'ExampleTel',
          'Your ExampleTel bill for month $m is ready',
          DateTime.utc(2026, m, 3),
          'Your monthly bill is ready. Total due: \$$amount',
        ),
      for (final (m, subject) in [
        (9, 'Your GoMobile 30-day pass has renewed'),
        (10, 'GoMobile: data pass renewed, receipt inside'),
        (11, 'Your GoMobile plan has renewed'),
      ])
        mail(
          'GoMobile',
          subject,
          DateTime.utc(2026, m, 20),
          'Your prepaid plan has renewed. Total \$15.00',
        ),
    ]);
  });
  tearDown(() => app.dispose());

  test('in the store reader: two services of one company', () async {
    final companies = await app.services.reads.run(_companies(_now));
    expect(companies.toSet(), {'telco.example', 'telco.example#s:gomobile'});
  });

  test('inline (no embedding): one subscription, as before', () async {
    final companies = await StoreReader.inline(app.store).run(_companies(_now));
    expect(companies, ['telco.example']);
  });

  test('hiding the company before it was told apart hides both', () {
    final found = [
      for (final key in ['telco.example', 'telco.example#s:gomobile'])
        Subscription(
          company: key,
          name: key,
          records: const [],
          cadence: null,
          amount: null,
          status: SubscriptionStatus.active,
          nextCharge: null,
        ),
    ];
    expect(hiddenAmong({'telco.example'}, found), {
      'telco.example',
      'telco.example#s:gomobile',
    });
  });

  test('the model file is the bundled one', () {
    expect(
      File('assets/models/mail-embed-54k-256d.bin').lengthSync(),
      14996052,
    );
  });
}
