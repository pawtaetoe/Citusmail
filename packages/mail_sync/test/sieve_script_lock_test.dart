// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:io';

import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_sync/mail_sync.dart';
import 'package:test/test.dart';

import 'support/fake_sieve.dart';

void main() {
  group('SieveScriptLock', () {
    final alice = AccountId(1);

    test(
      'one at a time; the user goes before waiting background work',
      () async {
        final lock = SieveScriptLock();
        final order = <String>[];
        final release = Completer<void>();
        final first = lock.run(alice, user: false, () async {
          await release.future;
          order.add('first');
        });
        final background = lock.run(
          alice,
          () async => order.add('background'),
          user: false,
        );
        final user = lock.run(alice, () async => order.add('user'), user: true);
        // Another account never waits.
        await lock.run(AccountId(2), () async => order.add('bob'), user: false);
        expect(order, ['bob']);

        release.complete();
        await Future.wait([first, background, user]);
        expect(order, ['bob', 'first', 'user', 'background']);
      },
    );

    test('a failed change lets the next one go', () async {
      final lock = SieveScriptLock();
      final failed = lock.run<void>(
        alice,
        () async => throw const MailConnectionException('lost'),
        user: false,
      );
      final next = lock.run(alice, () async => 'stored', user: true);
      await expectLater(failed, throwsA(isA<MailConnectionException>()));
      expect(await next, 'stored');
    });
  });

  group('rules and out-of-office reply on one server', () {
    late Directory directory;
    late MailStore store;
    late Account account;
    late FakeSieveServer server;
    late ServerRules rules;
    late VacationResponder vacation;
    final reply = VacationReply(on: true, subject: 'Away', message: 'Hi');

    setUp(() async {
      directory = Directory.systemTemp.createTempSync('sieve_lock_test');
      store = MailStore.open('${directory.path}/m.db', DatabaseKey.generate());
      account = store.accounts.add(
        NewAccount(
          email: 'alice@citusmail.test',
          username: 'alice@citusmail.test',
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
        ),
      );
      store.mailboxes.replaceAll(account.id, [
        ImapMailboxInfo(encodedName: 'INBOX', delimiter: '/', attributes: {}),
        ImapMailboxInfo(
          encodedName: 'Junk',
          delimiter: '/',
          attributes: {r'\Junk'},
        ),
      ]);
      store.settings.write(ServerRules.setting.key, 'on');
      store.blocks.block(BlockKind.address, 'pest@x.example');
      server = await FakeSieveServer.start(sieve: 'fileinto vacation');
      Future<ManageSieveClient> open(Account account) =>
          openFakeSieve(server, account);
      final lock = SieveScriptLock();
      rules = ServerRules(store, open, lock: lock);
      vacation = VacationResponder(open, lock: lock);
    });

    tearDown(() async {
      store.close();
      directory.deleteSync(recursive: true);
      await server.close();
    });

    // Holds the first change's PUTSCRIPT on the server while the second
    // starts, long enough for it to read and store if nothing stopped it.
    Future<void> overlap(
      Future<void> Function() first,
      Future<void> Function() second,
    ) async {
      final held = Completer<void>();
      final release = Completer<void>();
      server.beforeNextPut = () {
        held.complete();
        return release.future;
      };
      final running = first();
      await held.future;
      final waiting = second();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      release.complete();
      await Future.wait([running, waiting]);
    }

    void expectBoth() {
      expect(server.active, ServerRules.scriptName);
      final script = server.scripts[ServerRules.scriptName]!;
      expect(script, contains('pest@x.example'));
      expect(SieveVacation.parse(script), reply);
    }

    test('rules being stored, then the user saves: both kept', () async {
      await overlap(
        () => rules.run(account),
        () => vacation.write(account, reply, zone: Duration.zero),
      );
      expectBoth();
    });

    test('the user saving, then the rules run: both kept', () async {
      await overlap(
        () => vacation.write(account, reply, zone: Duration.zero),
        () => rules.run(account),
      );
      expectBoth();
    });
  }, skip: haveSieveCerts ? null : 'needs test-server certificates');
}
