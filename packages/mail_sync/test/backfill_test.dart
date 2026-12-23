// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Older mail downloaded over several syncs: a connection lost half way
// leaves no gap, and a gap left by an earlier version is filled.

import 'dart:convert';
import 'dart:io';

import 'package:mail_protocol/mail_protocol.dart' show SpecialUse;
import 'package:mail_sort/mail_sort.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_sync/mail_sync.dart';
import 'package:test/test.dart';

import 'support/fake_imap.dart';

void main() {
  final skip = FakeImap.skipReason;
  if (skip != null) {
    test('needs the test certificates', () {}, skip: skip);
    return;
  }

  late FakeImap server;
  late Directory directory;
  late MailStore store;
  late Account account;
  late SyncEngine engine;

  setUp(() async {
    server = await FakeImap.start(condstore: true);
    directory = Directory.systemTemp.createTempSync('backfill');
    store = MailStore.open('${directory.path}/mail.db', DatabaseKey.generate());
    account = server.addAccount(store);
    engine = SyncEngine(
      store,
      server.connector(),
      classifier: const HeaderRuleClassifier(),
      settings: const SyncSettings(
        initialWindow: 50,
        fetchBatch: 10,
        backfillBatch: 50,
      ),
    );
    server.folders['Archive'] = FakeFolder(specialUse: 'Archive');
    for (var i = 0; i < 120; i++) {
      server.folders['INBOX']!.add(subject: 'message $i');
    }
  });

  tearDown(() async {
    await engine.dispose();
    store.close();
    await server.close();
    directory.deleteSync(recursive: true);
  });

  StoredMailbox inbox() => store.mailboxes.inbox(account.id)!;
  List<int> stored() => store.messages.uids(inbox().id);
  List<int> onServer() => [
    for (final m in server.folders['INBOX']!.messages) m.uid,
  ];
  List<String> summaryFetches(int mark) => server
      .since(mark, 'UID FETCH')
      .where((c) => c.contains('ENVELOPE'))
      .toList();

  /// What an interrupted sync of 0.6.14 left: UIDs 21 to 60 missing, and
  /// a memo without the gap check.
  void leaveGap() {
    store.messages.removeUids(inbox().id, [
      for (var uid = 21; uid <= 60; uid++) uid,
    ]);
    final key = 'sync.folder.${inbox().id.value}';
    final memo = jsonDecode(store.settings.read(key)!) as Map<String, Object?>;
    store.settings.write(key, jsonEncode(memo..remove('g')));
  }

  test('a connection lost while older mail downloads leaves no gap', () async {
    await engine.syncAccount(account.id);
    expect(stored(), hasLength(50));

    server.folders['INBOX']!.add(subject: 'new');
    var fetches = 0;
    server.dropOn = (command) =>
        command.startsWith('UID FETCH') &&
        command.contains('ENVELOPE') &&
        ++fetches == 4; // the new mail, two older batches, then this
    expect(await engine.syncAccount(account.id), isNull);
    server.dropOn = null;
    expect(stored(), [for (var uid = 51; uid <= 121; uid++) uid]);

    // It goes on where it stopped, downloading nothing twice.
    final mark = server.commands.length;
    await engine.syncAccount(account.id);
    expect(stored(), onServer());
    expect(summaryFetches(mark), hasLength(5));
  });

  test('a gap left by an earlier version is filled, once', () async {
    for (var i = 0; i < 3; i++) {
      await engine.syncAccount(account.id);
    }
    expect(stored(), onServer());
    leaveGap();

    var mark = server.commands.length;
    await engine.syncAccount(account.id);
    expect(stored(), onServer());
    expect(summaryFetches(mark), hasLength(4), reason: 'only what is missing');

    // Then an unchanged folder costs a SELECT again.
    mark = server.commands.length;
    await engine.syncAccount(account.id);
    expect(server.since(mark, 'UID SEARCH'), isEmpty);
    expect(server.since(mark, 'UID FETCH'), isEmpty);
  });

  test('filling a gap leaves alone what the user moved away', () async {
    for (var i = 0; i < 3; i++) {
      await engine.syncAccount(account.id);
    }
    leaveGap();
    // Queued, and not to be replayed yet.
    final archive = store.mailboxes.bySpecialUse(
      account.id,
      SpecialUse.archive,
    )!;
    final entry = store.outbox.enqueue(
      account.id,
      MoveAction(
        mailboxId: inbox().id,
        uidValidity: 1,
        uids: const [100],
        targetMailboxId: archive.id,
      ),
      notBefore: DateTime.now().add(const Duration(hours: 1)),
    );
    store.messages.removeUids(inbox().id, const [100]);

    await engine.syncAccount(account.id);
    expect(store.outbox.byId(entry.id), isNotNull);
    expect(stored(), onServer().where((uid) => uid != 100));
  });
}
