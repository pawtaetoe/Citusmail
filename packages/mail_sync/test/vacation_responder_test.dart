// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';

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

    // The first session opens only once [release] completes.
    VacationResponder slowToOpen(Completer<void> release) {
      var sessions = 0;
      return VacationResponder((account) async {
        if (sessions++ == 0) await release.future;
        return openFakeSieve(server, account);
      });
    }

    // Long enough for a session that nothing holds back to finish.
    Future<void> others() =>
        Future<void>.delayed(const Duration(milliseconds: 300));

    test('a read during a save waits, and shows what was saved', () async {
      server = await FakeSieveServer.start(
        sieve: 'fileinto vacation date relational',
      );
      final release = Completer<void>();
      final shared = slowToOpen(release);
      final saving = shared.write(_account, _reply, zone: Duration.zero);
      final reading = shared.read(_account);
      await others();
      release.complete();
      await saving;
      expect((await reading).reply, _reply);
    });

    test('of two saves the last one stays, however slow the first', () async {
      server = await FakeSieveServer.start(
        sieve: 'fileinto vacation date relational',
      );
      final release = Completer<void>();
      final shared = slowToOpen(release);
      final off = VacationReply(on: false, subject: 'Away', message: 'Hi');
      final first = shared.write(_account, _reply, zone: Duration.zero);
      final last = shared.write(_account, off, zone: Duration.zero);
      await others();
      release.complete();
      await Future.wait([first, last]);
      expect((await shared.read(_account)).reply, off);
    });

    test('a read after a failed save shows what the server has', () async {
      server = await FakeSieveServer.start(sieve: 'fileinto vacation');
      final release = Completer<void>();
      final shared = slowToOpen(release);
      final saving = shared.write(_account, _reply, zone: Duration.zero);
      final reading = shared.read(_account);
      release.completeError(const MailConnectionException('down'));
      await expectLater(saving, throwsA(isA<MailConnectionException>()));
      expect((await reading).reply, isNull);
    });
  }, skip: haveSieveCerts ? null : 'needs test-server certificates');
}
