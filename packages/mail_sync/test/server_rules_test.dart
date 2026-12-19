// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:io';

import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_sync/mail_sync.dart';
import 'package:test/test.dart';

import 'support/fake_imap.dart';
import 'support/fake_sieve.dart';

ImapMailboxInfo _folder(String name, {String? use}) => ImapMailboxInfo(
  encodedName: name,
  delimiter: '/',
  attributes: {if (use != null) '\\$use'},
);

StoredMailbox _box(int id, String name, {bool selectable = true}) =>
    StoredMailbox(
      id: MailboxId(id),
      accountId: AccountId(1),
      encodedName: name,
      name: name,
      selectable: selectable,
      syncState: MailboxSyncState.empty,
      delimiter: '/',
    );

FolderRule _rule(int id, MailboxId mailboxId, RuleField field, String value) =>
    FolderRule(
      id: id,
      accountId: AccountId(1),
      mailboxId: mailboxId,
      field: field,
      value: value,
      appliesFrom: DateTime.utc(2026),
      createdAt: DateTime.utc(2026),
    );

void main() {
  group('SieveRules.script', () {
    final junk = _box(2, 'Junk');
    final receipts = _box(3, 'Receipts');
    final work = _box(4, 'Work/Ärger');

    test('nothing to run', () {
      expect(
        SieveRules.script(
          blocks: const [],
          blockTarget: junk,
          rules: const [],
          folders: const {},
          extensions: const {'fileinto'},
        ),
        isNull,
      );
    });

    test('blocks first (addresses, then domains), then rules in order', () {
      final script = SieveRules.script(
        blocks: [
          BlockedSender(
            id: 1,
            kind: BlockKind.domain,
            value: 'spam.example',
            since: DateTime.utc(2026),
          ),
          BlockedSender(
            id: 2,
            kind: BlockKind.address,
            value: 'pest@x.example',
            since: DateTime.utc(2026),
          ),
        ],
        blockTarget: junk,
        rules: [
          _rule(1, MailboxId(3), RuleField.fromDomain, 'shop.example'),
          _rule(2, MailboxId(4), RuleField.subject, 'Prüfung "Q3"'),
          _rule(3, MailboxId(4), RuleField.toAddress, 'alias@me.example'),
          _rule(4, MailboxId(3), RuleField.fromAddress, 'bills@power.example'),
          _rule(5, MailboxId(99), RuleField.fromAddress, 'gone@x.example'),
        ],
        folders: {MailboxId(3): receipts, MailboxId(4): work},
        extensions: const {'fileinto', 'comparator-i;unicode-casemap'},
      )!;
      expect(
        script,
        '# Citusmail: your blocked senders and folder rules, kept up to date\r\n'
        '# by the app. Changes made here are replaced.\r\n'
        'require ["fileinto", "comparator-i;unicode-casemap"];\r\n'
        'if address :is "from" "pest@x.example" {\r\n  fileinto "Junk";\r\n  stop;\r\n}\r\n'
        'if anyof (address :domain :is "from" "spam.example", '
        'address :domain :matches "from" "*.spam.example") {\r\n  fileinto "Junk";\r\n  stop;\r\n}\r\n'
        'if anyof (address :domain :is "from" "shop.example", '
        'address :domain :matches "from" "*.shop.example") {\r\n  fileinto "Receipts";\r\n  stop;\r\n}\r\n'
        'if header :contains :comparator "i;unicode-casemap" "subject" "Prüfung \\"Q3\\"" '
        '{\r\n  fileinto "Work/Ärger";\r\n  stop;\r\n}\r\n'
        'if address :is ["to", "cc"] "alias@me.example" {\r\n  fileinto "Work/Ärger";\r\n  stop;\r\n}\r\n'
        'if address :is "from" "bills@power.example" {\r\n  fileinto "Receipts";\r\n  stop;\r\n}\r\n',
      );
    });

    test('values can never break out of their string', () {
      final script = SieveRules.script(
        blocks: const [],
        blockTarget: null,
        rules: [
          _rule(1, MailboxId(3), RuleField.subject, 'a"; discard; #\\'),
          _rule(2, MailboxId(3), RuleField.subject, 'line\r\nbreak'),
        ],
        folders: {MailboxId(3): receipts},
        extensions: const {'fileinto'},
      )!;
      expect(script, contains(r'"a\"; discard; #\\"'));
      expect(script, contains('"line  break"'));
      expect(script, isNot(contains('unicode-casemap')));
      expect(script, contains('require "fileinto";'));
    });

    test('rules into the inbox or a folder that is gone are left out', () {
      expect(
        SieveRules.script(
          blocks: const [],
          blockTarget: null,
          rules: [_rule(1, MailboxId(5), RuleField.subject, 'x')],
          folders: {
            MailboxId(5): _box(5, 'INBOX'),
            MailboxId(6): _box(6, 'Old', selectable: false),
          },
          extensions: const {'fileinto'},
        ),
        isNull,
      );
    });
  });

  group('ServerRules', () {
    late Directory directory;
    late MailStore store;
    late Account account;
    late FakeSieveServer server;
    late DateTime now;
    late Map<String, StoredMailbox> boxes;

    ServerRules rules() => ServerRules(
      store,
      (account) => openFakeSieve(server, account),
      now: () => now,
    );

    setUp(() async {
      directory = Directory.systemTemp.createTempSync('server_rules_test');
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
      boxes = {
        for (final b in store.mailboxes.replaceAll(account.id, [
          _folder('INBOX'),
          _folder('Junk', use: 'Junk'),
          _folder('Receipts'),
        ]))
          b.name: b,
      };
      server = await FakeSieveServer.start();
      now = DateTime.utc(2026, 10, 25, 12);
    });

    tearDown(() async {
      store.close();
      directory.deleteSync(recursive: true);
      await server.close();
    });

    test('off: nothing is touched', () async {
      store.blocks.block(BlockKind.address, 'pest@x.example');
      expect(await rules().run(account), isNull);
      expect(server.sessions, 0);
    });

    test('on: stored and activated once; again only after a change', () async {
      store.settings.write(ServerRules.setting.key, 'on');
      store.blocks.block(BlockKind.address, 'pest@x.example');
      final first = await rules().run(account);
      expect(first!.state, ServerRulesState.active);
      expect(server.active, ServerRules.scriptName);
      expect(
        server.scripts[ServerRules.scriptName],
        contains('pest@x.example'),
      );
      expect(server.sessions, 1);

      // Nothing changed: no connection.
      now = now.add(const Duration(hours: 1));
      expect((await rules().run(account))!.state, ServerRulesState.active);
      expect(server.sessions, 1);

      store.folderRules.add(
        accountId: account.id,
        mailboxId: boxes['Receipts']!.id,
        field: RuleField.fromDomain,
        value: 'shop.example',
      );
      await rules().run(account);
      expect(server.sessions, 2);
      expect(server.scripts[ServerRules.scriptName], contains('Receipts'));
      expect(rules().status(account.id)!.state, ServerRulesState.active);
    });

    test('another active script is left alone', () async {
      store.settings.write(ServerRules.setting.key, 'on');
      store.blocks.block(BlockKind.address, 'pest@x.example');
      server
        ..scripts['roundcube'] = 'keep;'
        ..active = 'roundcube';
      final status = await rules().run(account);
      expect(status!.state, ServerRulesState.otherScriptActive);
      expect(status.detail, 'roundcube');
      expect(server.scripts.keys, ['roundcube']);
      expect(server.active, 'roundcube');
    });

    test('turned off, or nothing left: the script is removed', () async {
      store.settings.write(ServerRules.setting.key, 'on');
      final block = store.blocks.block(BlockKind.address, 'pest@x.example');
      await rules().run(account);
      expect(server.active, ServerRules.scriptName);

      store.blocks.unblock(block.id);
      expect(
        (await rules().run(account))!.state,
        ServerRulesState.nothingToRun,
      );
      expect(server.scripts, isEmpty);
      expect(server.active, isNull);

      store.blocks.block(BlockKind.address, 'pest@x.example');
      await rules().run(account);
      expect(server.active, ServerRules.scriptName);
      store.settings.write(ServerRules.setting.key, 'off');
      expect(await rules().run(account), isNull);
      expect(server.scripts, isEmpty);
      expect(rules().status(account.id), isNull);
    });

    test('an out-of-office reply in our script is kept', () async {
      store.settings.write(ServerRules.setting.key, 'on');
      final block = store.blocks.block(BlockKind.address, 'pest@x.example');
      await rules().run(account);
      final reply = VacationReply(on: true, subject: 'Away', message: 'Hi');
      server.scripts[ServerRules.scriptName] = SieveVacation.apply(
        server.scripts[ServerRules.scriptName]!,
        reply,
      );

      store.blocks.block(BlockKind.domain, 'spam.example');
      await rules().run(account);
      var script = server.scripts[ServerRules.scriptName]!;
      expect(script, contains('spam.example'));
      expect(SieveVacation.parse(script), reply);

      // Nothing left to run: the reply alone stays, still active.
      store.blocks
        ..unblock(block.id)
        ..unblock(store.blocks.all().single.id);
      await rules().run(account);
      script = server.scripts[ServerRules.scriptName]!;
      expect(script, SieveVacation.apply('', reply));
      expect(server.active, ServerRules.scriptName);

      store.blocks.block(BlockKind.address, 'pest@x.example');
      await rules().run(account);
      store.settings.write(ServerRules.setting.key, 'off');
      await rules().run(account);
      expect(
        server.scripts[ServerRules.scriptName],
        SieveVacation.apply('', reply),
      );
      expect(server.active, ServerRules.scriptName);
    });

    test('a server without ManageSieve is asked again after a day', () async {
      store.settings.write(ServerRules.setting.key, 'on');
      store.blocks.block(BlockKind.address, 'pest@x.example');
      var attempts = 0;
      final unsupported = ServerRules(store, (account) async {
        attempts++;
        throw const MailConnectionException('connection refused');
      }, now: () => now);
      expect(
        (await unsupported.run(account))!.state,
        ServerRulesState.notSupported,
      );
      await unsupported.run(account);
      expect(attempts, 1);
      now = now.add(const Duration(days: 2));
      await unsupported.run(account);
      expect(attempts, 2);
    });
  }, skip: haveSieveCerts ? null : 'needs test-server certificates');

  group('SyncEngine and the server rules', () {
    late FakeImap server;
    late Directory directory;
    late MailStore store;
    late Account account;

    setUp(() async {
      server = await FakeImap.start();
      directory = Directory.systemTemp.createTempSync('engine_rules_test');
      store = MailStore.open('${directory.path}/m.db', DatabaseKey.generate());
      account = server.addAccount(store);
      store.settings.write(ServerRules.setting.key, 'on');
      store.blocks.block(BlockKind.address, 'pest@x.example');
    });

    tearDown(() async {
      store.close();
      await server.close();
      directory.deleteSync(recursive: true);
    });

    Future<(AccountSyncReport?, int)> fullSync({bool? serverRules}) async {
      final connector = _CountingSieve(server.connector());
      final engine = serverRules == null
          ? SyncEngine(store, connector)
          : SyncEngine(store, connector, serverRules: serverRules);
      try {
        return (await engine.syncAccount(account.id), connector.sieves);
      } finally {
        await engine.dispose();
      }
    }

    test('by default a full sync brings the server in line', () async {
      final (report, sieves) = await fullSync();
      expect(report, isNotNull);
      expect(sieves, 1);
      expect(report!.serverRules, isNotNull);
    });

    test('left out: a full sync never touches the script', () async {
      final (report, sieves) = await fullSync(serverRules: false);
      expect(report, isNotNull);
      expect(sieves, 0);
      expect(report!.serverRules, isNull);
      expect(ServerRules.statusOf(store, account.id), isNull);
    });
  });
}

/// [inner], counting the ManageSieve sessions asked for (none is served).
final class _CountingSieve implements MailConnector {
  _CountingSieve(this._inner);

  final MailConnector _inner;
  int sieves = 0;

  @override
  Future<ImapClient> imap(Account account) => _inner.imap(account);

  @override
  Future<SmtpClient> smtp(Account account) => _inner.smtp(account);

  @override
  Future<ManageSieveClient> sieve(Account account) async {
    sieves++;
    throw const MailConnectionException('no ManageSieve (test)');
  }
}
