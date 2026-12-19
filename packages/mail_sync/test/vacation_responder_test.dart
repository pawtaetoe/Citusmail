// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_sync/mail_sync.dart';
import 'package:test/test.dart';

import 'support/fake_sieve.dart';

final _account = Account(
  id: AccountId(1),
  email: 'alice@citusmail.test',
  username: 'alice@citusmail.test',
  sortOrder: 0,
  createdAt: DateTime.utc(2026),
  imap: ServerSettings(
    host: 'mail.citusmail.test',
    port: 993,
    security: ConnectionSecurity.implicitTls,
  ),
  smtp: ServerSettings(
    host: 'mail.citusmail.test',
    port: 465,
    security: ConnectionSecurity.implicitTls,
  ),
);

final _reply = VacationReply(
  on: true,
  subject: 'Away "for now"',
  message: 'Hello,\nback on Monday.',
  start: DateTime(2026, 12, 20),
  end: DateTime(2026, 12, 28),
);

void main() {
  test('no ManageSieve: not supported', () async {
    final responder = VacationResponder(
      (_) async => throw const MailConnectionException('refused'),
    );
    expect(
      (await responder.read(_account)).support,
      VacationSupport.notSupported,
    );
  });

  test('other failures are passed on', () async {
    final responder = VacationResponder(
      (_) async => throw const MailProtocolException('bad reply'),
    );
    expect(responder.read(_account), throwsA(isA<MailException>()));
  });

  group('with a server', () {
    late FakeSieveServer server;
    VacationResponder responder() =>
        VacationResponder((account) => openFakeSieve(server, account));

    tearDown(() => server.close());

    test('ManageSieve without vacation', () async {
      server = await FakeSieveServer.start(sieve: 'fileinto');
      expect(
        (await responder().read(_account)).support,
        VacationSupport.noVacation,
      );
    });

    test('no script yet: none set; writing creates ours, active', () async {
      server = await FakeSieveServer.start(
        sieve: 'fileinto vacation date relational',
      );
      final before = await responder().read(_account);
      expect(before.support, VacationSupport.available);
      expect(before.reply, isNull);
      expect(before.dates, isTrue);

      await responder().write(_account, _reply, zone: const Duration(hours: 8));
      expect(server.active, ServerRules.scriptName);
      final script = server.scripts[ServerRules.scriptName]!;
      expect(script, contains(':addresses ["alice@citusmail.test"]'));
      expect(script, contains(':zone "+0800"'));
      expect((await responder().read(_account)).reply, _reply);
    });

    test("goes into the user's own active script, keeping it", () async {
      server = await FakeSieveServer.start(sieve: 'fileinto vacation');
      const own = 'require "fileinto";\r\nif true { fileinto "A"; }\r\n';
      server
        ..scripts['mine'] = own
        ..scripts['old'] = 'keep;\r\n'
        ..active = 'mine';
      final off = VacationReply(on: false, subject: 'Away', message: 'Hi');
      await responder().write(_account, off, zone: Duration.zero);
      expect(server.active, 'mine');
      expect(server.scripts['old'], 'keep;\r\n');
      expect(server.scripts.keys, unorderedEquals(['mine', 'old']));
      expect(SieveVacation.strip(server.scripts['mine']!), own);
      final state = await responder().read(_account);
      expect(state.reply, off);
      expect(state.dates, isFalse);
    });
  }, skip: haveSieveCerts ? null : 'needs test-server certificates');
}
