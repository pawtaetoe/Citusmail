// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:convert';
import 'dart:typed_data';

import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';
import 'package:test/test.dart';

import 'support/temp_store.dart';

ImapMailboxInfo folder(String name, {String? use}) => ImapMailboxInfo(
  encodedName: name,
  delimiter: '.',
  attributes: {if (use != null) '\\$use'},
);

MessageSummary summary(
  int uid, {
  String? subject,
  DateTime? at,
  MessageCategory category = MessageCategory.general,
  MessageFlags flags = MessageFlags.none,
  MailAddress? from,
  String? listId,
}) => MessageSummary(
  uid: uid,
  subject: subject ?? 'Message $uid',
  receivedAt: at ?? DateTime.utc(2026, 10, 1).add(Duration(minutes: uid)),
  category: category,
  listId: listId,
  flags: flags,
  from:
      from ??
      MailAddress(
        displayName: 'Sender $uid',
        localPart: 'sender$uid',
        domain: 'x.example',
      ),
);

void main() {
  late TempStore temp;
  late MailStore store;
  setUp(() {
    temp = TempStore.create();
    store = temp.store;
  });
  tearDown(() => temp.dispose());

  group('accounts', () {
    test('add, read, update and order', () {
      final a = temp.addAccount('alice@citusmail.test');
      final b = temp.addAccount('bob@citusmail.test');
      expect(store.accounts.all().map((x) => x.email), [
        'alice@citusmail.test',
        'bob@citusmail.test',
      ]);
      expect(a.keychainKey, 'account-${a.id}');
      store.accounts.update(
        Account(
          id: b.id,
          email: b.email,
          displayName: 'Bob',
          username: 'bob',
          imap: b.imap,
          smtp: ServerSettings(
            host: 'smtp.x.example',
            port: 587,
            security: ConnectionSecurity.startTls,
          ),
          sortOrder: -1,
          createdAt: b.createdAt,
        ),
      );
      final updated = store.accounts.byId(b.id)!;
      expect(updated.displayName, 'Bob');
      expect(updated.smtp.security, ConnectionSecurity.startTls);
      expect(store.accounts.all().first.id, b.id, reason: 'sort order');
    });

    test('the same address twice (any case) is refused', () {
      temp.addAccount('alice@citusmail.test');
      expect(
        () => temp.addAccount('ALICE@citusmail.test'),
        throwsA(isA<DuplicateAccountException>()),
      );
    });

    test('invalid settings are rejected before storing', () {
      expect(
        () => ServerSettings(
          host: 'bad host',
          port: 993,
          security: ConnectionSecurity.implicitTls,
        ),
        throwsArgumentError,
      );
      expect(
        () => ServerSettings(
          host: 'x.example',
          port: 0,
          security: ConnectionSecurity.implicitTls,
        ),
        throwsArgumentError,
      );
      expect(
        () => ServerSettings(
          host: 'x.example\r\nEVIL',
          port: 993,
          security: ConnectionSecurity.implicitTls,
        ),
        throwsArgumentError,
      );
    });

    test('an account id is never used again', () {
      final alice = temp.addAccount();
      final bob = temp.addAccount('bob@citusmail.test');
      store.accounts.remove(bob.id);
      final carol = temp.addAccount('carol@citusmail.test');
      expect(carol.id.value, greaterThan(bob.id.value));
      store.accounts.remove(alice.id);
      store.accounts.remove(carol.id);
      temp.reopen();
      store = temp.store;
      expect(
        temp.addAccount().id.value,
        greaterThan(carol.id.value),
        reason: 'none left, and after a restart',
      );
    });

    group('settings about an account', () {
      late Account alice;
      late Account bob;

      /// Everything kept about [account], under and inside its settings.
      void fill(Account account) {
        final id = account.id;
        final box = store.mailboxes.replaceAll(id, [folder('INBOX')]).single;
        store.messages.upsertSummaries(box.id, [summary(1)]);
        for (final name in OwnedSettings.accountNames) {
          store.settings.write(OwnedSettings.ofAccount(name, id), 'x');
        }
        for (final name in OwnedSettings.mailboxNames) {
          store.settings.write(OwnedSettings.ofMailbox(name, box.id), 'x');
        }
      }

      int messageOf(Account account) => store.messages
          .list(
            MessageQuery(mailboxIds: [store.mailboxes.inbox(account.id)!.id]),
          )
          .single
          .id
          .value;

      setUp(() {
        fill(alice = temp.addAccount());
        fill(bob = temp.addAccount('bob@citusmail.test'));
      });

      Set<String> keys() => {
        for (final row in store.database.select('SELECT key FROM settings'))
          row.columnAt(0) as String,
      };

      test('go with it, the others stay', () {
        final a = alice.id.value, b = bob.id.value;
        final bobsBox = store.mailboxes.inbox(bob.id)!.id.value;
        final ofBob = {
          for (final key in keys())
            if (key.endsWith('.$b') || key.endsWith('.$bobsBox')) key,
        };
        store.settings
          ..write('sync.account', '$b')
          ..write('app.notifications', 'off');
        store.accounts.remove(bob.id);
        expect(keys().intersection(ofBob), isEmpty);
        expect(store.settings.read('sync.account'), isNull);
        expect(store.settings.read('app.notifications'), 'off');
        for (final name in OwnedSettings.accountNames) {
          expect(store.settings.read('$name.$a'), 'x', reason: name);
        }
      });

      test('inside shared values go with it, the others stay', () {
        final a = alice.id.value, b = bob.id.value;
        final aMail = messageOf(alice), bMail = messageOf(bob);
        String unsubscribe(int id) => jsonEncode({'account': id, 'list': 'l'});
        store.settings
          ..write('sync.account', '$a')
          ..write('ui.openAccounts', '$a,$b')
          ..write('commandBar.recent', 'go.inbox,go.account.$b,go.account.$a')
          ..write('autoRead.failed', '$aMail:2,$bMail:3')
          ..write('offline.unreadable', '$aMail:2,$bMail:3')
          ..write(
            'followUps.list',
            jsonEncode([
              {'id': 'a@x.example', 'account': a},
              {'id': 'b@x.example', 'account': b},
            ]),
          )
          ..write(
            'unsubscribe.queued',
            jsonEncode([unsubscribe(b), unsubscribe(a)]),
          )
          ..write(
            'ai.sorting.log',
            jsonEncode([
              {'id': bMail, 'category': 'codes'},
              {'id': aMail, 'category': 'general'},
            ]),
          );
        store.accounts.remove(bob.id);
        expect(store.settings.read('sync.account'), '$a');
        expect(store.settings.read('ui.openAccounts'), '$a');
        expect(
          store.settings.read('commandBar.recent'),
          'go.inbox,go.account.$a',
        );
        expect(store.settings.read('autoRead.failed'), '$aMail:2');
        expect(store.settings.read('offline.unreadable'), '$aMail:2');
        expect(jsonDecode(store.settings.read('followUps.list')!), [
          {'id': 'a@x.example', 'account': a},
        ]);
        expect(jsonDecode(store.settings.read('unsubscribe.queued')!), [
          unsubscribe(a),
        ]);
        expect(jsonDecode(store.settings.read('ai.sorting.log')!), [
          {'id': aMail, 'category': 'general'},
        ]);
      });

      test('damaged shared values are left alone', () {
        store.settings
          ..write('followUps.list', '[{"account":')
          ..write('unsubscribe.queued', '["not json"]');
        store.accounts.remove(bob.id);
        expect(store.settings.read('followUps.list'), '[{"account":');
        expect(store.settings.read('unsubscribe.queued'), '["not json"]');
      });

      test('left by a version that kept them are not inherited', () {
        // As before ids were kept: the highest id is free again, and what
        // was stored for it is still there.
        store.database
          ..execute('DELETE FROM accounts WHERE id = ?', [bob.id.value])
          ..execute("DELETE FROM settings WHERE key = 'accounts.nextId'");
        final carol = temp.addAccount('carol@citusmail.test');
        expect(
          keys().where((key) => key.endsWith('.${carol.id.value}')),
          isEmpty,
        );
      });

      test('stay when removing it fails', () {
        final before = keys();
        expect(
          () => store.transaction(() {
            store.accounts.remove(bob.id);
            throw StateError('stopped');
          }),
          throwsStateError,
        );
        expect(keys(), before);
      });
    });

    test('removing an account removes everything stored for it', () {
      final a = temp.addAccount();
      final inbox = store.mailboxes.replaceAll(a.id, [folder('INBOX')]).single;
      store.messages.upsertSummaries(inbox.id, [summary(1)]);
      store.outbox.enqueue(
        a.id,
        SetFlagsAction(
          mailboxId: inbox.id,
          uidValidity: 1,
          uids: [1],
          add: [r'\Seen'],
        ),
      );
      store.accounts.remove(a.id);
      for (final table in [
        'mailboxes',
        'messages',
        'message_addresses',
        'message_headers',
        'outbox',
        'message_search',
      ]) {
        expect(
          store.database
              .select('SELECT count(*) FROM $table')
              .first
              .columnAt(0),
          0,
          reason: table,
        );
      }
    });

    test('one from another device waits for sign-in on this one', () {
      final at = DateTime.utc(2026, 11, 2, 8);
      final mine = temp.addAccount();
      final synced = store.accounts.addFromSync(
        NewAccount(
          email: 'alice@example.com',
          username: 'alice',
          imap: mine.imap,
          smtp: mine.smtp,
        ),
        createdAt: at,
      );
      expect(mine.needsSignIn, isFalse);
      expect(synced.needsSignIn, isTrue);
      expect(synced.createdAt, at);
      store.accounts.markSignedIn(synced.id);
      final signedIn = store.accounts.byId(synced.id)!;
      expect(signedIn.needsSignIn, isFalse);
      expect(signedIn.createdAt, at, reason: 'the sync time is kept');
    });

    test('removing one records it for the other devices', () {
      final a = temp.addAccount('Alice@example.com');
      final at = DateTime.utc(2026, 11, 2, 8);
      store.accounts.removeAndRecord(a, at: at, device: 'phone');
      expect(store.accounts.byId(a.id), isNull);
      final gone = store.appDataSync.tombstones().single;
      expect(gone.key, AppDataKeys.account('alice@example.com'));
      expect(gone.kind, 'account');
      expect(gone.deletedAt, at);
      expect(gone.device, 'phone');
    });
  });

  group('sign-in method', () {
    test('password by default; OAuth when asked', () {
      final plain = temp.addAccount();
      expect(plain.usesOAuth, isFalse);
      final outlook = store.accounts.add(
        NewAccount(
          email: 'me@outlook.example',
          username: 'me@outlook.example',
          imap: ServerSettings(
            host: 'outlook.office365.com',
            port: 993,
            security: ConnectionSecurity.implicitTls,
          ),
          smtp: ServerSettings(
            host: 'smtp-mail.outlook.com',
            port: 587,
            security: ConnectionSecurity.startTls,
          ),
          oauthProvider: 'microsoft',
        ),
      );
      expect(outlook.oauthProvider, 'microsoft');
      expect(store.accounts.byId(outlook.id)!.usesOAuth, isTrue);

      // Moved to a password (an app password in place of a sign-in), and
      // back.
      store.accounts.setSignIn(outlook.id);
      expect(store.accounts.byId(outlook.id)!.usesOAuth, isFalse);
      store.accounts.setSignIn(outlook.id, oauthProvider: 'google');
      expect(store.accounts.byId(outlook.id)!.oauthProvider, 'google');
    });
  });

  group('mailboxes', () {
    late Account account;
    setUp(() => account = temp.addAccount());

    test('special folders are chosen by flag, not name (Namecheap layout)', () {
      store.mailboxes.replaceAll(account.id, [
        folder('INBOX'),
        folder('INBOX.Junk'),
        folder('INBOX.spam', use: 'Junk'),
        folder('INBOX.Sent', use: 'Sent'),
      ]);
      expect(
        store.mailboxes.bySpecialUse(account.id, SpecialUse.junk)!.encodedName,
        'INBOX.spam',
      );
      expect(
        store.mailboxes.bySpecialUse(account.id, SpecialUse.sent)!.encodedName,
        'INBOX.Sent',
      );
      expect(store.mailboxes.inbox(account.id)!.encodedName, 'INBOX');
      expect(
        store.mailboxes.bySpecialUse(account.id, SpecialUse.trash),
        isNull,
      );
    });

    test('a server with no SPECIAL-USE flags gets the roles by name', () {
      store.mailboxes.replaceAll(account.id, [
        folder('INBOX'),
        folder('INBOX.Drafts'),
        folder('INBOX.Sent'),
        folder('INBOX.Trash'),
        folder('INBOX.Spam'),
        folder('INBOX.Archive'),
      ]);
      String? named(SpecialUse use) =>
          store.mailboxes.bySpecialUse(account.id, use)?.encodedName;
      expect(named(SpecialUse.drafts), 'INBOX.Drafts');
      expect(named(SpecialUse.sent), 'INBOX.Sent');
      expect(named(SpecialUse.trash), 'INBOX.Trash');
      expect(named(SpecialUse.junk), 'INBOX.Spam');
      expect(named(SpecialUse.archive), 'INBOX.Archive');
      final sent = store.mailboxes
          .forAccount(account.id)
          .firstWhere((m) => m.encodedName == 'INBOX.Sent');
      expect(store.mailboxes.byId(sent.id)!.specialUse, SpecialUse.sent);

      // The server starts flagging another folder: the flag takes over.
      store.mailboxes.replaceAll(account.id, [
        folder('INBOX'),
        folder('INBOX.Sent'),
        folder('INBOX.Outgoing', use: 'Sent'),
      ]);
      expect(named(SpecialUse.sent), 'INBOX.Outgoing');
      expect(store.mailboxes.byId(sent.id)!.specialUse, isNull);
    });

    test('replaceAll adds, updates and removes, keeping sync state', () {
      final first = store.mailboxes.replaceAll(account.id, [
        folder('INBOX'),
        folder('Old'),
      ]);
      final inbox = first.firstWhere((m) => m.isInbox);
      final old = first.firstWhere((m) => m.encodedName == 'Old');
      store.mailboxes.saveSyncState(
        inbox.id,
        MailboxSyncState(
          uidValidity: 7,
          uidNext: 10,
          highestModSeq: 99,
          lastSyncAt: DateTime.utc(2026),
        ),
      );
      store.messages.upsertSummaries(old.id, [summary(1)]);

      final second = store.mailboxes.replaceAll(account.id, [
        folder('INBOX'),
        folder('New', use: 'Archive'),
      ]);
      expect(
        second.map((m) => m.encodedName),
        unorderedEquals(['INBOX', 'New']),
      );
      final kept = store.mailboxes.byId(inbox.id)!;
      expect(kept.syncState.uidValidity, 7);
      expect(kept.syncState.highestModSeq, 99);
      expect(
        store.messages.uids(old.id),
        isEmpty,
        reason: 'folder gone, so are its messages',
      );
    });

    test('a new UIDVALIDITY drops the cached messages of that folder only', () {
      final folders = store.mailboxes.replaceAll(account.id, [
        folder('INBOX'),
        folder('Other'),
      ]);
      final inbox = folders.firstWhere((m) => m.isInbox),
          other = folders.firstWhere((m) => !m.isInbox);
      store.messages.upsertSummaries(inbox.id, [summary(1), summary(2)]);
      store.messages.upsertSummaries(other.id, [summary(1)]);
      store.mailboxes.saveSyncState(
        inbox.id,
        const MailboxSyncState(uidValidity: 1, highestModSeq: 5),
      );
      store.mailboxes.resetForUidValidity(inbox.id, 2);
      expect(store.messages.uids(inbox.id), isEmpty);
      expect(store.messages.uids(other.id), [1]);
      final state = store.mailboxes.byId(inbox.id)!.syncState;
      expect(state.uidValidity, 2);
      expect(state.highestModSeq, isNull);
    });
  });

  group('messages', () {
    late Account account;
    late StoredMailbox inbox;
    setUp(() {
      account = temp.addAccount();
      inbox = store.mailboxes.replaceAll(account.id, [folder('INBOX')]).single;
    });

    test('upsert is idempotent and updates in place', () {
      store.messages.upsertSummaries(inbox.id, [summary(1), summary(2)]);
      store.messages.upsertSummaries(inbox.id, [
        summary(1, subject: 'Changed'),
        summary(2),
      ]);
      expect(store.messages.uids(inbox.id), [1, 2]);
      expect(store.messages.byUid(inbox.id, 1)!.subject, 'Changed');
    });

    test('addresses, selected headers and flags round-trip', () {
      store.messages.upsertSummaries(inbox.id, [
        MessageSummary(
          uid: 1,
          receivedAt: DateTime.utc(2026),
          from: const MailAddress(
            displayName: 'Ana',
            localPart: 'ana',
            domain: 'x.example',
          ),
          to: const [
            MailAddress(localPart: 'a', domain: 'x.example'),
            MailAddress(localPart: 'b', domain: 'x.example'),
          ],
          flags: MessageFlags.fromImap([r'\Seen', r'\Flagged', r'$Forwarded']),
          headers: const {
            'List-Unsubscribe': ['<https://x.example/u>'],
            'list-id': ['<l.x.example>'],
          },
        ),
      ]);
      final m = store.messages.byUid(inbox.id, 1)!;
      expect(m.from!.displayName, 'Ana');
      expect(store.messages.addresses(m.id, 'to').map((a) => a.address), [
        'a@x.example',
        'b@x.example',
      ]);
      expect(store.messages.headers(m.id), {
        'list-id': ['<l.x.example>'],
        'list-unsubscribe': ['<https://x.example/u>'],
      });
      expect(m.flags.seen && m.flags.flagged && !m.flags.answered, isTrue);
      expect(m.flags.toImap(), {r'\Seen', r'\Flagged', r'$Forwarded'});

      store.messages.updateFlags(inbox.id, [
        (uid: 1, flags: MessageFlags.none, modSeq: 42),
      ]);
      final updated = store.messages.byId(m.id)!;
      expect(updated.flags.seen, isFalse);
      expect(updated.modSeq, 42);
    });

    test('the topmost value of a header in the newest messages', () {
      store.messages.upsertSummaries(inbox.id, [
        for (var uid = 1; uid <= 4; uid++)
          MessageSummary(
            uid: uid,
            receivedAt: DateTime.utc(2026, 1, uid),
            headers: {
              if (uid != 2)
                'Authentication-Results': ['top $uid', 'lower $uid'],
            },
          ),
      ]);
      expect(
        store.messages.firstHeaderValues(inbox.id, 'Authentication-Results'),
        ['top 4', 'top 3', null, 'top 1'],
      );
      expect(
        store.messages.firstHeaderValues(
          inbox.id,
          'authentication-results',
          limit: 2,
        ),
        ['top 4', 'top 3'],
      );
    });

    test('removing UIDs removes everything about those messages', () {
      store.messages.upsertSummaries(inbox.id, [
        summary(1, subject: 'findme quarterly'),
        summary(2),
      ]);
      final id = store.messages.byUid(inbox.id, 1)!.id;
      store.messages.saveBody(
        id,
        Uint8List.fromList(utf8.encode('raw')),
        searchableText: 'body words',
      );
      store.messages.removeUids(inbox.id, [1]);
      expect(store.messages.uids(inbox.id), [2]);
      expect(store.messages.body(id), isNull);
      expect(store.messages.search('quarterly'), isEmpty);
      expect(store.messages.highestUid(inbox.id), 2);
    });

    test('unified inbox across accounts, by category, with keyset paging', () {
      final bob = temp.addAccount('bob@citusmail.test');
      final bobFolders = store.mailboxes.replaceAll(bob.id, [
        folder('INBOX'),
        folder('Archive'),
      ]);
      final bobInbox = bobFolders.firstWhere((m) => m.isInbox);
      final bobArchive = bobFolders.firstWhere((m) => !m.isInbox);
      store.messages.upsertSummaries(inbox.id, [
        for (var i = 1; i <= 30; i++)
          summary(
            i,
            category: i.isEven
                ? MessageCategory.newsletters
                : MessageCategory.general,
          ),
      ]);
      store.messages.upsertSummaries(bobInbox.id, [
        for (var i = 1; i <= 30; i++)
          summary(
            i,
            at: DateTime.utc(2026, 9, 1).add(Duration(hours: i)),
            category: MessageCategory.newsletters,
          ),
      ]);
      store.messages.upsertSummaries(bobArchive.id, [
        summary(1, category: MessageCategory.newsletters),
      ]);

      final seen = <MessageId>[];
      StoredMessage? cursor;
      while (true) {
        final page = store.messages.list(
          MessageQuery(
            inboxesOnly: true,
            category: MessageCategory.newsletters,
            before: cursor,
            limit: 7,
          ),
        );
        if (page.isEmpty) break;
        seen.addAll(page.map((m) => m.id));
        cursor = page.last;
      }
      expect(
        seen,
        hasLength(15 + 30),
        reason: 'all inbox newsletters, archive excluded',
      );
      expect(
        seen.toSet(),
        hasLength(seen.length),
        reason: 'no duplicates across pages',
      );
      final all = store.messages.list(
        const MessageQuery(
          inboxesOnly: true,
          category: MessageCategory.newsletters,
          limit: 500,
        ),
      );
      expect(
        all.map((m) => m.id).toList(),
        seen,
        reason: 'newest first, same order as paging',
      );
      expect(
        all.first.accountId,
        account.id,
        reason: 'alice\'s October mail is newer than bob\'s September mail',
      );
    });

    test('unread filter and count', () {
      store.messages.upsertSummaries(inbox.id, [
        summary(1, flags: MessageFlags.fromImap([r'\Seen'])),
        summary(2),
        summary(3),
      ]);
      expect(store.messages.unreadCount(inbox.id), 2);
      expect(
        store.messages
            .list(MessageQuery(mailboxIds: [inbox.id], unreadOnly: true))
            .map((m) => m.uid),
        [3, 2],
      );
    });

    group('search', () {
      setUp(() {
        store.messages.upsertSummaries(inbox.id, [
          summary(1, subject: 'Quarterly report for München'),
          summary(2, subject: '會議通知：明天上午十點'),
          summary(
            3,
            subject: 'Lunch?',
            from: const MailAddress(
              displayName: 'Bob Example',
              localPart: 'bob',
              domain: 'citusmail.test',
            ),
          ),
          summary(4, subject: '100% off; DROP TABLE messages; --'),
        ]);
        final id = store.messages.byUid(inbox.id, 3)!.id;
        store.messages.saveBody(
          id,
          Uint8List(0),
          searchableText: 'Shall we try the noodle place?',
        );
      });

      List<int> uids(String q) =>
          store.messages.search(q).map((m) => m.uid).toList();

      test('words in subject, sender and body', () {
        expect(uids('quarterly'), [1]);
        expect(uids('bob@citusmail'), [3]);
        expect(uids('noodle'), [3]);
        expect(uids('lunch noodle'), [3], reason: 'all terms must match');
        expect(uids('lunch quarterly'), isEmpty);
      });

      test('accents are ignored', () {
        expect(uids('munchen'), [1]);
      });

      test(
        'Chinese: 3+ characters via the index, 2 characters via the fallback',
        () {
          expect(uids('會議通知'), [2]);
          expect(uids('會議'), [2]);
          expect(uids('十點'), [2]);
        },
      );

      test('typed syntax is literal: no errors, no wildcard matches', () {
        for (final hostile in [
          '"',
          'a"b',
          'NEAR(x y)',
          '*',
          'OR',
          'AND NOT',
          '%',
          '_',
          r'\',
          "'); DROP TABLE messages; --",
          'subject:x',
        ]) {
          expect(
            () => store.messages.search(hostile),
            returnsNormally,
            reason: hostile,
          );
        }
        expect(uids('%'), [
          4,
        ], reason: 'only the subject containing a literal %');
        expect(uids('_'), isEmpty);
        expect(uids('DROP TABLE'), [4]);
        expect(
          store.messages.uids(inbox.id),
          hasLength(4),
          reason: 'table still there',
        );
      });

      test('empty search finds nothing', () {
        expect(uids('   '), isEmpty);
      });
    });

    test('raw bodies are stored and returned exactly', () {
      store.messages.upsertSummaries(inbox.id, [summary(1)]);
      final id = store.messages.byUid(inbox.id, 1)!.id;
      final raw = Uint8List.fromList(List.generate(70000, (i) => i % 256));
      store.messages.saveBody(id, raw, searchableText: '');
      expect(store.messages.body(id), raw);
    });
  });

  group('messages with files', () {
    const header = 'x-citusmail-file';
    String file(String name, [String type = 'application/pdf']) =>
        jsonEncode({'name': name, 'type': type, 'size': 1000});
    late Account account;
    late Map<String, StoredMailbox> boxes;

    MessageSummary withFiles(
      int uid,
      String subject,
      List<String> files, {
      MessageCategory category = MessageCategory.general,
      String sender = 'priya@studio.example',
      String? name,
    }) => MessageSummary(
      uid: uid,
      subject: subject,
      receivedAt: DateTime.utc(2026, 10, 1).add(Duration(hours: uid)),
      from: MailAddress(
        displayName: name,
        localPart: sender.split('@').first,
        domain: sender.split('@').last,
      ),
      category: category,
      hasAttachments: true,
      headers: {if (files.isNotEmpty) header: files},
    );

    setUp(() {
      account = temp.addAccount();
      boxes = {
        for (final b in store.mailboxes.replaceAll(account.id, [
          folder('INBOX'),
          folder('Archive', use: 'Archive'),
          folder('Sent', use: 'Sent'),
          folder('Trash', use: 'Trash'),
          folder('Junk', use: 'Junk'),
          folder('Drafts', use: 'Drafts'),
          folder(StoredMailbox.appDataName),
        ]))
          b.name: b,
      };
      store.messages.upsertSummaries(boxes['INBOX']!.id, [
        withFiles(
          1,
          'Lease for Flat 4',
          [file('Lease agreement.pdf')],
          name: 'Harbour Lettings',
          sender: 'tenancies@harbour.example',
        ),
        withFiles(
          2,
          'Weekly deals',
          [file('catalogue.pdf')],
          category: MessageCategory.newsletters,
          sender: 'news@shop.example',
        ),
        // Not downloaded and never looked at: its files are unknown.
        withFiles(3, 'Photos from the weekend', []),
        // Plain mail: no files.
        summary(4, subject: 'Lunch?'),
      ]);
      store.messages.upsertSummaries(boxes['Archive']!.id, [
        withFiles(5, 'Q3 budget', [file('budget.xlsx', 'application/zip')]),
      ]);
      store.messages.upsertSummaries(boxes['Sent']!.id, [
        withFiles(6, 'Signed form', [
          file('form signed.pdf'),
        ], sender: 'alice@citusmail.test'),
      ]);
      for (final name in [
        'Trash',
        'Junk',
        'Drafts',
        StoredMailbox.appDataName,
      ]) {
        store.messages.upsertSummaries(boxes[name]!.id, [
          withFiles(7, 'In $name', [file('$name.pdf')]),
        ]);
      }
    });

    List<String> subjects(
      Iterable<({StoredMessage message, List<String> files, bool downloaded})>
      rows,
    ) => [for (final r in rows) r.message.subject!];

    test(
      'every folder but Trash, Junk, Drafts and sync data, newest first',
      () {
        final rows = store.messages.withAttachments(header: header);
        expect(subjects(rows), [
          'Signed form',
          'Q3 budget',
          'Photos from the weekend',
          'Weekly deals',
          'Lease for Flat 4',
        ]);
        expect(rows.last.files, [file('Lease agreement.pdf')]);
        expect(rows[2].files, isEmpty);
        expect(rows.every((r) => !r.downloaded), isTrue);
      },
    );

    test('from people only; paging', () {
      expect(
        subjects(
          store.messages.withAttachments(header: header, peopleOnly: true),
        ),
        isNot(contains('Weekly deals')),
      );
      final first = store.messages.withAttachments(header: header, limit: 2);
      final next = store.messages.withAttachments(
        header: header,
        limit: 2,
        before: first.last.message,
      );
      expect(subjects(next), ['Photos from the weekend', 'Weekly deals']);
    });

    test('search by file name, sender or subject; typed text is literal', () {
      List<String> find(String words) => subjects(
        store.messages.withAttachments(header: header, words: words.split(' ')),
      );
      expect(find('agreement'), ['Lease for Flat 4']);
      expect(find('harbour'), ['Lease for Flat 4']);
      expect(find('budget'), ['Q3 budget']);
      expect(find('lease pdf'), ['Lease for Flat 4']);
      // "application" is in the stored type, not the name.
      expect(find('application'), isEmpty);
      expect(find('100%'), isEmpty);
      expect(find('Trash'), isEmpty);
    });

    test('unknown files: not stored and not downloaded', () {
      expect(
        store.messages.withUnknownFiles(header: header).map((m) => m.subject),
        ['Photos from the weekend'],
      );
      final photos = store.messages.byUid(boxes['INBOX']!.id, 3)!;
      store.messages.setHeader(photos.id, header, [
        file('IMG_0412.jpg', 'image/jpeg'),
        file('IMG_0413.jpg', 'image/jpeg'),
      ]);
      expect(store.messages.withUnknownFiles(header: header), isEmpty);
      expect(store.messages.headers(photos.id)[header], hasLength(2));
      expect(
        subjects(
          store.messages.withAttachments(header: header, words: ['0413']),
        ),
        ['Photos from the weekend'],
      );
      // Other kept headers stay; none removes it again.
      store.messages.setHeader(photos.id, header, const []);
      expect(store.messages.headers(photos.id), isEmpty);
      // A message that is gone gets nothing.
      store.messages.setHeader(MessageId(99999), header, [file('x.pdf')]);
      expect(store.messages.headers(MessageId(99999)), isEmpty);
    });

    test('a downloaded message counts as known', () {
      final photos = store.messages.byUid(boxes['INBOX']!.id, 3)!;
      store.messages.saveBody(
        photos.id,
        Uint8List.fromList(utf8.encode('Subject: x\r\n\r\nhi')),
        searchableText: 'hi',
      );
      expect(store.messages.withUnknownFiles(header: header), isEmpty);
      expect(
        store.messages
            .withAttachments(header: header)
            .firstWhere((r) => r.message.id == photos.id)
            .downloaded,
        isTrue,
      );
    });
  });

  group('outbox', () {
    late Account account;
    setUp(() => account = temp.addAccount());

    test('every action type round-trips through storage', () {
      final actions = <OutboxAction>[
        SetFlagsAction(
          mailboxId: MailboxId(1),
          uidValidity: 9,
          uids: [1, 2],
          add: [r'\Seen'],
          remove: [r'\Flagged'],
        ),
        MoveAction(
          mailboxId: MailboxId(1),
          uidValidity: 9,
          uids: [3],
          targetMailboxId: MailboxId(2),
        ),
        DeleteAction(mailboxId: MailboxId(1), uidValidity: 9, uids: [4]),
        RemoveDraftAction(
          mailboxId: MailboxId(5),
          messageId: 'draft-1@citusmail.test',
        ),
      ];
      for (final action in actions) {
        store.outbox.enqueue(account.id, action);
      }
      store.outbox.enqueue(
        account.id,
        AppendAction(mailboxId: MailboxId(2), flags: [r'\Draft']),
        data: Uint8List.fromList([1, 2]),
      );
      store.outbox.enqueue(
        account.id,
        SendAction(
          from: 'alice@citusmail.test',
          recipients: ['bob@citusmail.test'],
          sentMailboxId: MailboxId(3),
        ),
        data: Uint8List.fromList([3]),
      );
      final due = store.outbox.due(account.id);
      expect(due.map((e) => e.action.encode()), [
        ...actions.map((a) => a.encode()),
        AppendAction(mailboxId: MailboxId(2), flags: [r'\Draft']).encode(),
        SendAction(
          from: 'alice@citusmail.test',
          recipients: ['bob@citusmail.test'],
          sentMailboxId: MailboxId(3),
        ).encode(),
      ]);
      expect(due.last.data, [3]);
    });

    test('the draft copy an action replaces is kept, and read strictly', () {
      const copy = DraftCopy(mailboxId: MailboxId(4), uidValidity: 9, uid: 7);
      final send = SendAction(
        from: 'alice@citusmail.test',
        recipients: ['bob@citusmail.test'],
        replaces: copy,
      );
      for (final action in [
        AppendAction(mailboxId: MailboxId(4), replaces: copy),
        send,
        send.markAccepted(),
      ]) {
        final read = OutboxAction.decode(action.encode());
        final replaces = switch (read) {
          AppendAction(:final replaces) => replaces,
          SendAction(:final replaces) => replaces,
          _ => null,
        };
        expect(replaces?.toJson(), copy.toJson());
      }
      expect(
        () => OutboxAction.decode(
          '{"type":"append","mailboxId":4,"flags":[],'
          '"replaces":{"mailboxId":4,"uidValidity":9,"uid":0}}',
        ),
        throwsFormatException,
      );

      AppendAction read(String action) =>
          OutboxAction.decode(action) as AppendAction;
      final named = AppendAction(mailboxId: MailboxId(4), replacesId: 'a@x');
      expect(read(named.encode()).replacesId, 'a@x');
      // As versions before it wrote them.
      const older = '{"type":"append","mailboxId":4,"flags":[]}';
      expect(read(older).replacesId, isNull);
      expect(read(older).replaces, isNull);
    });

    test('the folders queued changes touch, per account', () {
      final boxes = store.mailboxes.replaceAll(account.id, [
        folder('INBOX'),
        folder('Archive', use: 'Archive'),
        folder('Trash', use: 'Trash'),
      ]);
      final [inbox, archive, trash] = [for (final b in boxes) b.id];
      final other = temp.addAccount('bob@citusmail.test');
      int queue(AccountId id, OutboxAction action) => store.outbox
          .enqueue(id, action, data: action is SendAction ? Uint8List(1) : null)
          .id;

      final move = queue(
        account.id,
        MoveAction(
          mailboxId: inbox,
          uidValidity: 9,
          uids: [1],
          targetMailboxId: archive,
        ),
      );
      final delete = queue(
        account.id,
        DeleteAction(mailboxId: archive, uidValidity: 9, uids: [2]),
      );
      // No Sent folder: the account is still named, so its queue goes.
      final send = queue(
        other.id,
        SendAction(from: 'bob@citusmail.test', recipients: ['a@x.example']),
      );
      final flag = queue(
        account.id,
        SetFlagsAction(
          mailboxId: inbox,
          uidValidity: 9,
          uids: [3],
          add: [r'\Seen'],
        ),
      );

      expect(store.foldersOfQueued([move]), {
        account.id: {inbox, archive},
      });
      expect(store.foldersOfQueued([delete, send]), {
        account.id: {archive, trash},
        other.id: <MailboxId>{},
      });
      expect(store.foldersOfQueued([flag]), {
        account.id: {inbox},
      });
      expect(store.foldersOfQueued(const []), isEmpty);
    });

    test('retry later, give up, retry by hand, complete', () {
      final entry = store.outbox.enqueue(
        account.id,
        DeleteAction(mailboxId: MailboxId(1), uidValidity: 9, uids: [1]),
      );
      final now = DateTime.utc(2026, 10, 21, 12);
      store.outbox.retryLater(
        entry.id,
        'offline',
        now.add(const Duration(minutes: 5)),
      );
      expect(store.outbox.due(account.id, now: now), isEmpty);
      expect(
        store.outbox
            .due(account.id, now: now.add(const Duration(minutes: 6)))
            .single
            .attempts,
        1,
      );

      store.outbox.markFailed(entry.id, 'NO [NONEXISTENT] folder gone');
      expect(
        store.outbox.due(account.id, now: now.add(const Duration(days: 1))),
        isEmpty,
      );
      expect(store.outbox.all(account.id).single.state, OutboxState.failed);

      store.outbox.retryFailed(entry.id);
      expect(store.outbox.pendingCount(account.id), 1);
      store.outbox.complete(entry.id);
      expect(store.outbox.all(account.id), isEmpty);
    });

    test('put off: tried, pending and not due yet, of this account', () {
      final other = temp.addAccount('robin@citusmail.test');
      final now = DateTime.utc(2026, 10, 21, 12);
      final later = now.add(const Duration(minutes: 5));
      OutboxEntry queue(AccountId accountId, {DateTime? notBefore}) =>
          store.outbox.enqueue(
            accountId,
            DeleteAction(mailboxId: MailboxId(1), uidValidity: 9, uids: [1]),
            notBefore: notBefore,
          );
      final waiting = queue(account.id);
      store.outbox.retryLater(waiting.id, 'offline', later);
      queue(account.id, notBefore: later); // Not tried.
      final failed = queue(account.id);
      store.outbox.retryLater(failed.id, 'offline', later);
      store.outbox.markFailed(failed.id, 'refused');
      store.outbox.retryLater(queue(other.id).id, 'offline', later);

      List<int> putOff(DateTime at) => [
        for (final e in store.outbox.putOff(account.id, now: at)) e.id,
      ];
      expect(putOff(now), [waiting.id]);
      expect(putOff(later), isEmpty, reason: 'due by then');
    });

    test('a corrupted entry is marked failed and does not block the queue', () {
      store.database.execute(
        "INSERT INTO outbox (account_id, action, created_at) VALUES (?, '{\"type\":\"wipeEverything\"}', 0)",
        [account.id],
      );
      store.outbox.enqueue(
        account.id,
        DeleteAction(mailboxId: MailboxId(1), uidValidity: 9, uids: [1]),
      );
      final due = store.outbox.due(account.id);
      expect(due.single.action, isA<DeleteAction>());
      expect(
        store.database
            .select("SELECT count(*) FROM outbox WHERE state = 'failed'")
            .first
            .columnAt(0),
        1,
      );
    });

    test('invalid actions are rejected', () {
      expect(
        () => SetFlagsAction(
          mailboxId: MailboxId(1),
          uidValidity: 9,
          uids: [],
          add: ['x'],
        ),
        throwsArgumentError,
      );
      expect(
        () => SetFlagsAction(
          mailboxId: MailboxId(1),
          uidValidity: 9,
          uids: [0],
          add: ['x'],
        ),
        throwsArgumentError,
      );
      expect(
        () => MoveAction(
          mailboxId: MailboxId(1),
          uidValidity: 9,
          uids: [1],
          targetMailboxId: MailboxId(1),
        ),
        throwsArgumentError,
      );
      expect(
        () => store.outbox.enqueue(
          account.id,
          SendAction(from: 'a@x', recipients: ['b@x']),
        ),
        throwsArgumentError,
        reason: 'send needs the message data',
      );
      for (final bad in [
        '[]',
        '{"type":"move","mailboxId":"1","uids":[1],"targetMailboxId":2}',
        '{"type":"setFlags","mailboxId":1,"uidValidity":9,"uids":[-1],"add":[],"remove":[]}',
        '{"type":"delete","mailboxId":1,"uids":[1]}',
        '{"type":"setFlags","mailboxId":1,"uidValidity":9,"uids":[1],"add":[],"remove":[]}',
      ]) {
        expect(
          () => OutboxAction.decode(bad),
          throwsFormatException,
          reason: bad,
        );
      }
    });

    group('scheduled sends', () {
      final at = DateTime.utc(2026, 11, 5, 7); // Thu 8:00 in Berlin
      SendAction scheduled() => SendAction(
        from: 'alice@citusmail.test',
        recipients: ['bob@x.example'],
        sentMailboxId: MailboxId(3),
        schedule: SendSchedule(
          at: at,
          draft: '{"v":1,"subject":"Quarterly numbers"}',
          followUps: const [7],
        ),
      );

      test('the schedule round-trips, and survives SMTP acceptance', () {
        final entry = store.outbox.enqueue(
          account.id,
          scheduled(),
          data: Uint8List.fromList([1]),
          notBefore: at,
        );
        final action = store.outbox.byId(entry.id)!.action as SendAction;
        expect(action.schedule!.at, at);
        expect(action.schedule!.draft, contains('Quarterly numbers'));
        expect(action.schedule!.followUps, [7]);
        expect(action.failureNoticed, isFalse);
        expect(action.encode(), scheduled().encode());

        final accepted = action.markAccepted();
        expect(accepted.smtpAccepted, isTrue);
        expect(accepted.schedule!.at, at);
        final noticed = accepted.withFailureNoticed(true);
        expect(
          (OutboxAction.decode(noticed.encode()) as SendAction).failureNoticed,
          isTrue,
        );
        expect(noticed.schedule!.followUps, [7]);
      });

      test('a failure noticed under the older layout stays noticed', () {
        final old = OutboxAction.decode(
          '{"type":"send","from":"a@x.example","recipients":["b@x"],'
          '"schedule":{"at":1793862000000,"draft":"{}","followUps":[],'
          '"failureNoticed":true}}',
        );
        expect((old as SendAction).failureNoticed, isTrue);
      });

      test('a plain send keeps its draft for editing after a failure', () {
        final plain = SendAction(
          from: 'a@x.example',
          recipients: ['b@x'],
          draft: '{"v":1,"subject":"Lunch"}',
        ).withFailureNoticed(true).markAccepted();
        final back = OutboxAction.decode(plain.encode()) as SendAction;
        expect(back.draft, contains('Lunch'));
        expect(back.failureNoticed, isTrue);
      });

      test('a plain send stays as it was stored before', () {
        final plain = SendAction(from: 'a@x.example', recipients: ['b@x']);
        expect(plain.toJson().containsKey('schedule'), isFalse);
        expect(
          (OutboxAction.decode(
            '{"type":"send","from":"a@x.example","recipients":["b@x"],'
            '"sentMailboxId":null,"smtpAccepted":false}',
          ) as SendAction).schedule,
          isNull,
        );
      });

      test('is not due before its time, also after a restart', () {
        store.outbox.enqueue(
          account.id,
          scheduled(),
          data: Uint8List.fromList([1]),
          notBefore: at,
        );
        final before = at.subtract(const Duration(seconds: 1));
        expect(store.outbox.due(account.id, now: before), isEmpty);
        temp.reopen();
        store = temp.store;
        expect(store.outbox.due(account.id, now: before), isEmpty);
        final due = store.outbox.due(account.id, now: at).single;
        expect((due.action as SendAction).schedule!.at, at);
        expect(store.outbox.sends(), hasLength(1));
      });

      test('a damaged schedule makes the entry fail, never send early', () {
        for (final bad in [
          '{"type":"send","from":"a@x","recipients":["b@x"],"schedule":1}',
          ('{"type":"send","from":"a@x","recipients":["b@x"],'
              '"schedule":{"at":"soon","draft":"","followUps":[]}}'),
          ('{"type":"send","from":"a@x","recipients":["b@x"],'
              '"schedule":{"at":1,"draft":"","followUps":[]}}'),
          ('{"type":"send","from":"a@x","recipients":["b@x"],'
              '"schedule":{"at":1790000000000,"draft":"","followUps":[0]}}'),
        ]) {
          expect(
            () => OutboxAction.decode(bad),
            throwsFormatException,
            reason: bad,
          );
        }
      });
    });
  });

  group('smart inbox', () {
    late Account alice;
    late StoredMailbox inbox;
    late StoredMailbox sent;
    late StoredMailbox important;

    MailAddress address(String a) =>
        MailAddress(localPart: a.split('@').first, domain: a.split('@').last);

    setUp(() {
      alice = temp.addAccount();
      final boxes = store.mailboxes.replaceAll(alice.id, [
        folder('INBOX'),
        folder('Sent', use: 'Sent'),
        folder('Important', use: 'Important'),
      ]);
      inbox = boxes.firstWhere((b) => b.isInbox);
      sent = boxes.firstWhere((b) => b.specialUse == SpecialUse.sent);
      important = boxes.firstWhere((b) => b.specialUse == SpecialUse.important);
    });

    Set<String?> section(SmartSection s, {List<AccountId>? accounts}) => store
        .messages
        .list(MessageQuery.smart(s, accountIds: accounts, limit: 500))
        .map((m) => m.subject)
        .toSet();

    test('every inbox message is in exactly one section', () {
      // Alice wrote to Carol (as Cc) and sent message <q@x>.
      store.messages.upsertSummaries(sent.id, [
        MessageSummary(
          uid: 1,
          receivedAt: DateTime.utc(2026),
          messageId: 'q@x',
          from: address('alice@citusmail.test'),
          to: [address('dave@x.example')],
          cc: [address('Carol@X.example')],
        ),
      ]);
      store.messages.upsertSummaries(inbox.id, [
        summary(1, subject: 'stranger'),
        summary(2, subject: 'from carol', from: address('carol@x.example')),
        MessageSummary(
          uid: 3,
          subject: 'reply to alice',
          receivedAt: DateTime.utc(2026, 2),
          inReplyTo: 'q@x',
          from: address('erin@x.example'),
        ),
        summary(
          4,
          subject: 'server says important',
          flags: MessageFlags.fromImap([r'$Important']),
        ),
        MessageSummary(
          uid: 5,
          subject: 'in gmail important folder',
          receivedAt: DateTime.utc(2026, 3),
          messageId: 'imp@x',
        ),
        summary(
          6,
          subject: 'newsletter from carol',
          from: address('carol@x.example'),
          category: MessageCategory.newsletters,
        ),
        summary(7, subject: 'alert', category: MessageCategory.notifications),
        summary(
          8,
          subject: 'pinned newsletter',
          category: MessageCategory.newsletters,
          flags: MessageFlags.fromImap([r'\Flagged', r'\Seen']),
        ),
      ]);
      store.messages.upsertSummaries(important.id, [
        MessageSummary(
          uid: 1,
          receivedAt: DateTime.utc(2026, 3),
          messageId: 'imp@x',
        ),
      ]);

      expect(section(SmartSection.pinned), {'pinned newsletter'});
      expect(section(SmartSection.important), {
        'from carol',
        'reply to alice',
        'server says important',
        'in gmail important folder',
      });
      expect(section(SmartSection.general), {'stranger'});
      expect(section(SmartSection.newsletters), {'newsletter from carol'});
      expect(section(SmartSection.notifications), {'alert'});

      final counts = store.messages.sectionCounts();
      expect(counts[SmartSection.important]!.total, 4);
      expect(counts[SmartSection.important]!.unread, 4);
      expect(counts[SmartSection.pinned]!.total, 1);
      expect(counts[SmartSection.pinned]!.unread, 0);
      expect(
        counts.values.fold<int>(0, (sum, c) => sum + c.total),
        8,
        reason: 'only inbox messages, each counted once',
      );
      expect(
        store.messages.list(const MessageQuery.inbox(limit: 500)),
        hasLength(8),
      );
    });

    test('sections follow later changes: writing to someone, pinning', () {
      store.messages.upsertSummaries(inbox.id, [
        summary(1, subject: 'from dave', from: address('dave@x.example')),
        MessageSummary(
          uid: 2,
          subject: 'thread',
          receivedAt: DateTime.utc(2026, 4),
          inReplyTo: 'later@x',
          from: address('erin@x.example'),
        ),
      ]);
      expect(section(SmartSection.general), {'from dave', 'thread'});

      // Alice writes to Dave, in reply to nothing; and sends <later@x>.
      store.messages.upsertSummaries(sent.id, [
        MessageSummary(
          uid: 9,
          receivedAt: DateTime.utc(2026, 5),
          messageId: 'later@x',
          to: [address('DAVE@x.example')],
        ),
      ]);
      expect(section(SmartSection.important), {'from dave', 'thread'});

      final dave = store.messages
          .list(const MessageQuery.smart(SmartSection.important))
          .first;
      store.messages.updateFlags(inbox.id, [
        (
          uid: dave.uid,
          flags: MessageFlags.fromImap([r'\Flagged']),
          modSeq: null,
        ),
      ]);
      expect(section(SmartSection.pinned), {dave.subject});
      expect(section(SmartSection.important), hasLength(1));
    });

    test('mail from the user to themselves is not Important for that', () {
      // Alice mails herself: the Sent copy, the copy that arrives in the
      // inbox, and a reply to it. Being her own recipient makes nothing
      // Important (and would otherwise look up every inbox address);
      // the reply still is, as a reply to her sent message.
      store.messages.upsertSummaries(sent.id, [
        MessageSummary(
          uid: 1,
          receivedAt: DateTime.utc(2026),
          messageId: 'self@x',
          from: address('alice@citusmail.test'),
          to: [address('Alice@citusmail.test')],
        ),
      ]);
      store.messages.upsertSummaries(inbox.id, [
        MessageSummary(
          uid: 1,
          subject: 'note to self',
          receivedAt: DateTime.utc(2026),
          messageId: 'self@x',
          from: address('alice@citusmail.test'),
        ),
        MessageSummary(
          uid: 2,
          subject: 'reply to self',
          receivedAt: DateTime.utc(2026, 2),
          inReplyTo: 'self@x',
          from: address('alice@citusmail.test'),
        ),
      ]);
      expect(section(SmartSection.general), {'note to self'});
      expect(section(SmartSection.important), {'reply to self'});
      expect(store.messages.byUid(sent.id, 1)!.section, SmartSection.general);
    });

    test('flag changes on many messages refresh every section', () {
      store.messages.upsertSummaries(inbox.id, [
        for (var i = 1; i <= 1200; i++) summary(i),
      ]);
      final pin = MessageFlags.fromImap([r'\Flagged']);
      store.messages.updateFlags(inbox.id, [
        for (var i = 1; i <= 1200; i++) (uid: i, flags: pin, modSeq: null),
      ]);
      expect(store.messages.sectionCounts()[SmartSection.pinned]!.total, 1200);
      store.messages.updateFlags(inbox.id, [
        for (var i = 1; i <= 1200; i++)
          (uid: i, flags: MessageFlags.none, modSeq: null),
      ]);
      final counts = store.messages.sectionCounts();
      expect(counts[SmartSection.pinned]!.total, 0);
      expect(counts[SmartSection.general]!.total, 1200);
    });

    test('lists read an index in date order, never the whole folder', () {
      for (final query in [
        const MessageQuery.smart(SmartSection.general),
        const MessageQuery.inbox(),
        const MessageQuery(unreadOnly: true),
      ]) {
        final plan = store.messages
            .debugQueryPlan(query, mailboxId: inbox.id)
            .join(' | ');
        expect(plan, contains('USING INDEX'), reason: plan);
        expect(
          plan,
          isNot(contains('TEMP B-TREE')),
          reason: 'no sorting: $plan',
        );
      }
      final pins = store.messages
          .debugQueryPlan(const MessageQuery(flaggedOnly: true))
          .join(' | ');
      expect(pins, contains('messages_pinned'), reason: pins);
      expect(pins, isNot(contains('TEMP B-TREE')), reason: pins);
    });

    test('sections can be limited to one account', () {
      final bob = temp.addAccount('bob@citusmail.test');
      final bobInbox = store.mailboxes.replaceAll(bob.id, [
        folder('INBOX'),
      ]).single;
      store.messages.upsertSummaries(inbox.id, [summary(1, subject: 'a')]);
      store.messages.upsertSummaries(bobInbox.id, [summary(1, subject: 'b')]);
      expect(section(SmartSection.general), {'a', 'b'});
      expect(section(SmartSection.general, accounts: [bob.id]), {'b'});
      expect(
        store.messages
            .sectionCounts(accountIds: [alice.id])[SmartSection.general]!
            .total,
        1,
      );
    });

    test('pins across every folder', () {
      store.messages.upsertSummaries(sent.id, [
        summary(
          1,
          subject: 'pinned sent',
          flags: MessageFlags.fromImap([r'\Flagged']),
        ),
        summary(2, subject: 'plain sent'),
      ]);
      expect(
        store.messages
            .list(const MessageQuery(flaggedOnly: true))
            .map((m) => m.subject),
        ['pinned sent'],
      );
    });

    test('Gmail copies in All Mail, Starred and Important show once', () {
      final gmail = temp.addAccount('me@gmail.com');
      final folders = {
        for (final f in store.mailboxes.replaceAll(gmail.id, [
          folder('INBOX'),
          folder('[Gmail].All Mail', use: 'All'),
          folder('[Gmail].Starred', use: 'Flagged'),
          folder('[Gmail].Important', use: 'Important'),
        ]))
          f.name: f,
      };
      final all = folders['[Gmail].All Mail']!;
      final starred = folders['[Gmail].Starred']!;
      expect(starred.isView, isTrue);
      expect(folders['[Gmail].Important']!.isView, isTrue);
      expect(all.isView, isTrue);
      expect(folders['INBOX']!.isView, isFalse);

      final pin = MessageFlags.fromImap([r'\Flagged']);
      MessageSummary copy(int uid, String id, {bool pinned = true}) =>
          MessageSummary(
            uid: uid,
            subject: 'gmail $id',
            messageId: '$id@gmail.example',
            receivedAt: DateTime.utc(2026, 10, 2).add(Duration(minutes: uid)),
            flags: pinned ? pin : MessageFlags.none,
          );
      // In the inbox, also in All Mail and Starred.
      store.messages.upsertSummaries(folders['INBOX']!.id, [copy(1, 'inbox')]);
      // Archived: only in All Mail and Starred.
      store.messages.upsertSummaries(all.id, [
        copy(11, 'inbox'),
        copy(12, 'archived'),
        copy(13, 'only-in-all'),
      ]);
      store.messages.upsertSummaries(starred.id, [
        copy(21, 'inbox'),
        copy(22, 'archived'),
        // Starred only (All Mail not synced that far back yet).
        copy(23, 'old'),
      ]);
      store.messages.upsertSummaries(folders['[Gmail].Important']!.id, [
        copy(31, 'inbox'),
      ]);

      List<(String, MailboxId)> pins() => [
        for (final m in store.messages.list(
          MessageQuery(flaggedOnly: true, accountIds: [gmail.id]),
        ))
          (m.subject!, m.mailboxId),
      ];
      expect(
        pins(),
        unorderedEquals([
          ('gmail inbox', folders['INBOX']!.id),
          ('gmail archived', all.id),
          ('gmail only-in-all', all.id),
          ('gmail old', starred.id),
        ]),
      );
      expect(
        store.messages.search('gmail').map((m) => m.mailboxId).toList(),
        hasLength(4),
      );
      // Inside one folder every message is listed.
      expect(
        store.messages.list(MessageQuery(mailboxIds: [starred.id])),
        hasLength(3),
      );
    });

    test('re-sorting reads stored mail and writes new decisions', () {
      store.messages.upsertSummaries(inbox.id, [
        MessageSummary(
          uid: 1,
          receivedAt: DateTime.utc(2026),
          from: address('news@shop.example'),
          headers: const {
            'List-Unsubscribe': ['<mailto:u@shop.example>'],
          },
        ),
      ]);
      final batch = store.messages.sortable();
      expect(batch.single.from?.address, 'news@shop.example');
      expect(batch.single.headers, {
        'list-unsubscribe': ['<mailto:u@shop.example>'],
      });
      expect(store.messages.sortable(afterId: batch.last.id), isEmpty);
      store.messages.updateCategories([
        CategoryDecision(
          messageId: batch.single.id,
          category: MessageCategory.newsletters,
          source: CategorySource.rule,
          listId: 'l.shop.example',
        ),
      ]);
      final m = store.messages.byUid(inbox.id, 1)!;
      expect(m.category, MessageCategory.newsletters);
      expect(m.listId, 'l.shop.example');
    });

    test('quoted local parts round-trip', () {
      const quoted = MailAddress(
        localPart: 'john "jd" doe',
        domain: 'x.example',
      );
      store.messages.upsertSummaries(inbox.id, [summary(1, from: quoted)]);
      final stored = store.messages.byUid(inbox.id, 1)!.from!;
      expect(stored.localPart, 'john "jd" doe');
      expect(stored.address, quoted.address);
    });

    test('categories are stored under their schema names', () {
      expect(MessageCategory.general.storageName, 'people');
      for (final c in MessageCategory.values) {
        expect(MessageCategory.fromStorage(c.storageName), c);
      }
      expect(() => MessageCategory.fromStorage('x'), throwsFormatException);
    });
  });

  group('undo snapshots', () {
    test('bodies are kept while they fit; the rest come back undownloaded', () {
      final account = temp.addAccount();
      final inbox = store.mailboxes.replaceAll(account.id, [
        folder('INBOX'),
      ]).single;
      store.messages.upsertSummaries(inbox.id, [
        summary(1, subject: 'first invoice'),
        summary(2, subject: 'second invoice'),
        summary(3, subject: 'quarterly budget'),
      ]);
      final ids = [
        for (var uid = 1; uid <= 3; uid++)
          store.messages.byUid(inbox.id, uid)!.id,
      ];
      for (final id in ids) {
        store.messages.saveBody(
          id,
          Uint8List(1000),
          searchableText: 'uniquebodyword$id',
        );
      }
      final all = store.messages.snapshot(ids);
      expect(all.bodies, hasLength(3));
      expect(all.bodiesLeftOut, 0);

      // 2,500 bytes: the first two bodies fit, the third does not.
      final some = store.messages.snapshot(ids, bodyBytes: 2500);
      expect(some.bodies.map((b) => b['message_id']), [ids[0], ids[1]]);
      expect(some.bodiesLeftOut, 1);
      expect(some.messages, hasLength(3), reason: 'every summary is kept');

      store.messages.removeUids(inbox.id, [1, 2, 3]);
      final back = store.messages.restore(some);
      expect(back.keys, unorderedEquals(ids));
      expect(store.messages.body(ids[0]), hasLength(1000));
      expect(
        store.messages.body(ids[2]),
        isNull,
        reason: 'downloaded again when opened',
      );
      expect(
        store.messages.search('uniquebodyword${ids[0]}').map((m) => m.id),
        [ids[0]],
      );
      expect(store.messages.search('uniquebodyword${ids[2]}'), isEmpty);
      expect(store.messages.search('quarterly').map((m) => m.id), [
        ids[2],
      ], reason: 'the subject stays searchable');
    });
  });

  group('sending with undo', () {
    late Account account;
    setUp(() => account = temp.addAccount());

    OutboxEntry send({DateTime? notBefore}) => store.outbox.enqueue(
      account.id,
      SendAction(
        from: 'alice@citusmail.test',
        recipients: ['bob@citusmail.test'],
      ),
      data: Uint8List.fromList([1]),
      notBefore: notBefore,
    );

    test('a delayed entry is not due until its time', () {
      final now = DateTime.now();
      final entry = send(notBefore: now.add(const Duration(seconds: 5)));
      expect(store.outbox.due(account.id, now: now), isEmpty);
      expect(
        store.outbox
            .due(account.id, now: now.add(const Duration(seconds: 6)))
            .map((e) => e.id),
        [entry.id],
      );
      expect(store.outbox.sends().single.id, entry.id);
    });

    test('cancel is all or nothing, and never once an entry is due', () {
      final now = DateTime.now();
      final later = now.add(const Duration(seconds: 5));
      final a = send(notBefore: later);
      final b = store.outbox.enqueue(
        account.id,
        RemoveDraftAction(mailboxId: MailboxId(1), messageId: 'd@x'),
        notBefore: later,
      );
      final immediate = send();
      expect(store.outbox.cancel([a.id, immediate.id], now: now), isFalse);
      expect(store.outbox.byId(a.id), isNotNull, reason: 'nothing cancelled');
      expect(
        store.outbox.cancel([
          a.id,
          b.id,
        ], now: later.subtract(const Duration(milliseconds: 500))),
        isFalse,
        reason: 'too close to its time',
      );
      expect(store.outbox.cancel([a.id, b.id], now: now), isTrue);
      expect(store.outbox.byId(a.id), isNull);
      expect(store.outbox.byId(b.id), isNull);
      expect(
        store.outbox.cancel([a.id], now: now),
        isFalse,
        reason: 'already gone',
      );
    });

    group('a claimed send', () {
      final now = DateTime.utc(2026, 11, 5, 8);
      final until = now.add(const Duration(minutes: 2));
      final later = now.add(const Duration(minutes: 3));

      /// The stored attempts and not-before time of [id].
      (int, DateTime) stored(int id) {
        final entry = store.outbox.byId(id)!;
        return (entry.attempts, entry.notBefore);
      }

      test('is claimed once, until the claim runs out', () {
        final entry = send(notBefore: now);
        final before = store.outbox.claimSend(entry.id, now: now, until: until);
        expect((before!.attempts, before.notBefore), (0, now));
        expect(stored(entry.id), (1, until));
        expect(store.outbox.due(account.id, now: now), isEmpty);

        final justBefore = until.subtract(const Duration(milliseconds: 1));
        for (final (at, claimed) in [(justBefore, false), (until, true)]) {
          expect(
            store.outbox.claimSend(entry.id, now: at, until: later) != null,
            claimed,
            reason: '$at',
          );
        }
      });

      test('only one of two connections to the store gets it', () {
        final entry = send(notBefore: now);
        final other = MailStore.open(temp.path, temp.key);
        addTearDown(other.close);
        final claims = [
          for (final s in [other, store])
            s.outbox.claimSend(entry.id, now: now, until: until),
        ];
        expect(claims, [isNotNull, isNull]);
      });

      test('can\'t be cancelled', () {
        final entry = send(notBefore: now);
        store.outbox.claimSend(entry.id, now: now, until: until);
        expect(store.outbox.cancel([entry.id], now: now), isFalse);
        expect(store.outbox.byId(entry.id), isNotNull);
      });

      test('must be a send that is due, not sent and not failed', () {
        final early = send(notBefore: until);
        final failed = send();
        store.outbox.markFailed(failed.id, 'rejected');
        final sent = send();
        store.outbox.updateAction(
          sent.id,
          (sent.action as SendAction).markAccepted(),
        );
        final change = store.outbox.enqueue(
          account.id,
          RemoveDraftAction(mailboxId: MailboxId(1), messageId: 'd@x'),
        );
        const gone = 9999;
        for (final id in [early.id, failed.id, sent.id, change.id, gone]) {
          expect(
            store.outbox.claimSend(id, now: now, until: until),
            isNull,
            reason: '$id',
          );
        }
        expect(stored(early.id), (0, until), reason: 'untouched');
      });

      test('is released as it was, or renewed, only by who holds it', () {
        final entry = send(notBefore: now);
        final before = store.outbox.claimSend(
          entry.id,
          now: now,
          until: until,
        )!;
        expect(
          store.outbox.renewClaim(entry.id, held: until, until: later),
          isTrue,
        );
        expect(stored(entry.id), (1, later));
        // The first claim's end isn't the entry's any more.
        expect(
          store.outbox.renewClaim(entry.id, held: until, until: until),
          isFalse,
        );
        expect(store.outbox.releaseClaim(before, held: until), isFalse);
        expect(stored(entry.id), (1, later));

        expect(store.outbox.releaseClaim(before, held: later), isTrue);
        expect(stored(entry.id), (0, now));
      });

      test('once accepted is due for its copy, never to be sent', () {
        final entry = send(notBefore: now);
        final before = store.outbox.claimSend(
          entry.id,
          now: now,
          until: until,
        )!;
        expect(store.outbox.acceptClaimed(before).smtpAccepted, isTrue);
        final due = store.outbox.due(account.id, now: now).single;
        expect((due.action as SendAction).smtpAccepted, isTrue);
        expect((due.attempts, due.notBefore), (0, now));
        expect(
          store.outbox.claimSend(entry.id, now: now, until: until),
          isNull,
        );
      });

      test('gone when accepted: another entry with its id is not marked', () {
        final entry = send(notBefore: now);
        final before = store.outbox.claimSend(
          entry.id,
          now: now,
          until: until,
        )!;
        store.accounts.remove(account.id);
        final bob = temp.addAccount('bob@citusmail.test');
        final other = store.outbox.enqueue(
          bob.id,
          SendAction(from: 'bob@citusmail.test', recipients: ['a@x.example']),
          data: Uint8List.fromList([2]),
          notBefore: now,
        );
        store.outbox.acceptClaimed(
          OutboxEntry(
            id: other.id,
            accountId: before.accountId,
            action: before.action,
            state: before.state,
            attempts: before.attempts,
            createdAt: before.createdAt.subtract(const Duration(seconds: 1)),
            notBefore: before.notBefore,
          ),
        );
        final kept = store.outbox.byId(other.id)!.action as SendAction;
        expect(kept.smtpAccepted, isFalse);
      });
    });

    test('only failed entries can be discarded', () {
      final entry = send();
      expect(store.outbox.discardFailed(entry.id), isFalse);
      store.outbox.markFailed(entry.id, 'rejected');
      expect(store.outbox.discardFailed(entry.id), isTrue);
      expect(store.outbox.sends(), isEmpty);
    });

    test('only sent entries can be dismissed', () {
      final entry = send();
      expect(store.outbox.dismissSent(entry.id), isFalse);
      store.outbox.markFailed(entry.id, 'rejected');
      expect(store.outbox.dismissSent(entry.id), isFalse);
      store.outbox.updateAction(
        entry.id,
        (entry.action as SendAction).markAccepted(),
      );
      expect(store.outbox.dismissSent(entry.id), isTrue);
      expect(store.outbox.dismissSent(entry.id), isFalse, reason: 'gone');
      expect(store.outbox.sends(), isEmpty);
    });

    test('a discarded entry comes back as it was', () {
      final entry = send();
      store.outbox.markFailed(entry.id, 'rejected');
      final failed = store.outbox.byId(entry.id)!;
      store.outbox.discardFailed(entry.id);

      final back = store.outbox.restore(failed)!;
      expect(back.id, entry.id);
      expect(back.state, OutboxState.failed);
      expect(back.lastError, 'rejected');
      expect(back.attempts, failed.attempts);
      expect(back.data, failed.data);
      expect(back.createdAt, failed.createdAt);

      // Its id is taken: it comes back under one never used.
      final other = send();
      store.outbox.complete(other.id);
      final again = store.outbox.restore(failed)!;
      expect(again.id, greaterThan(other.id));
      expect(again.lastError, 'rejected');
      expect(store.outbox.sends(), hasLength(2));
    });

    test('an id is never used again', () {
      final sent = send();
      store.outbox.complete(sent.id);
      final next = send();
      expect(next.id, greaterThan(sent.id));

      store.outbox.complete(next.id);
      temp.reopen();
      store = temp.store;
      final other = MailStore.open(temp.path, temp.key);
      addTearDown(other.close);
      final fromOther = other.outbox.enqueue(
        account.id,
        RemoveDraftAction(mailboxId: MailboxId(1), messageId: 'd@x'),
      );
      expect(fromOther.id, greaterThan(next.id), reason: 'after a restart');
      other.outbox.complete(fromOther.id);
      expect(
        send().id,
        greaterThan(fromOther.id),
        reason: 'given by another connection',
      );
    });

    test('nor is one an earlier version gave', () {
      // As that version queued it: SQLite chose the id, nothing noted it.
      store.database.execute(
        'INSERT INTO outbox (account_id, action, created_at) VALUES (?, ?, 0)',
        [
          account.id.value,
          RemoveDraftAction(mailboxId: MailboxId(1), messageId: 'd@x').encode(),
        ],
      );
      final old = store.outbox.all(account.id).single;
      store.outbox.complete(old.id);
      expect(send().id, isNot(old.id));
    });

    test('remove-draft actions need a real Message-ID', () {
      for (final bad in ['', 'a b@x', '<a@x>', 'a\r\n@x']) {
        expect(
          () => RemoveDraftAction(mailboxId: MailboxId(1), messageId: bad),
          throwsArgumentError,
          reason: bad,
        );
      }
    });
  });

  group('drafts', () {
    late Account account;
    setUp(() => account = temp.addAccount());

    test('save, update with attachments, delete', () {
      final id = store.drafts.save(
        accountId: account.id,
        content: '{"subject":"one"}',
        attachments: [
          StoredDraftAttachment(
            fileName: 'a.txt',
            mimeType: 'text/plain',
            data: Uint8List.fromList([1, 2]),
          ),
        ],
      );
      expect(store.drafts.byId(id)!.content, '{"subject":"one"}');
      expect(store.drafts.attachments(id).single.fileName, 'a.txt');

      store.drafts.save(
        id: id,
        accountId: account.id,
        content: '{"subject":"two"}',
        attachments: const [],
        savedMessageId: 'v1@citusmail.test',
      );
      final draft = store.drafts.byId(id)!;
      expect(draft.content, '{"subject":"two"}');
      expect(draft.savedMessageId, 'v1@citusmail.test');
      expect(store.drafts.attachments(id), isEmpty);
      expect(store.drafts.all(), hasLength(1));

      store.drafts.delete(id);
      expect(store.drafts.byId(id), isNull);
      expect(
        () => store.drafts.save(
          id: id,
          accountId: account.id,
          content: '{}',
          attachments: const [],
        ),
        throwsStateError,
      );
    });

    test('drafts are listed and counted per account', () {
      final other = temp.addAccount('bob@citusmail.test');
      expect(store.drafts.countsByAccount(), isEmpty);
      int save(Account a, String content) => store.drafts.save(
        accountId: a.id,
        content: content,
        attachments: const [],
      );
      final first = save(account, '{"subject":"one"}');
      save(other, '{"subject":"other"}');
      final second = save(account, '{"subject":"two"}');

      expect(store.drafts.forAccount(account.id).map((d) => d.id), [
        first,
        second,
      ]);
      expect(store.drafts.countsByAccount(), {account.id: 2, other.id: 1});

      store.drafts.delete(first);
      expect(store.drafts.countsByAccount(), {account.id: 1, other.id: 1});
    });

    test('drafts go with their account', () {
      final id = store.drafts.save(
        accountId: account.id,
        content: '{}',
        attachments: const [],
      );
      store.accounts.remove(account.id);
      expect(store.drafts.byId(id), isNull);
    });
  });

  group('address suggestions', () {
    test('people written to rank first; typed text is literal', () {
      final account = temp.addAccount();
      final boxes = store.mailboxes.replaceAll(account.id, [
        folder('INBOX'),
        folder('Sent', use: 'Sent'),
      ]);
      final inbox = boxes.firstWhere((b) => b.isInbox);
      final sent = boxes.firstWhere((b) => !b.isInbox);
      MailAddress a(String s, [String? n]) => MailAddress(
        displayName: n,
        localPart: s.split('@').first,
        domain: s.split('@').last,
      );
      store.messages.upsertSummaries(sent.id, [
        MessageSummary(
          uid: 1,
          receivedAt: DateTime.utc(2026),
          to: [a('carol@x.example', 'Carol')],
        ),
      ]);
      store.messages.upsertSummaries(inbox.id, [
        summary(1, from: a('caroline@x.example', 'Caroline')),
        summary(2, from: a('caroline@x.example', 'Caroline')),
        summary(
          3,
          from: a('news@carousel.example'),
          category: MessageCategory.newsletters,
        ),
        summary(4, from: a('per_cent@x.example')),
      ]);
      expect(store.messages.suggestAddresses('car').map((m) => m.address), [
        'carol@x.example',
        'caroline@x.example',
      ]);
      expect(
        store.messages.suggestAddresses('Carol').first.displayName,
        'Carol',
      );
      expect(store.messages.suggestAddresses('%'), isEmpty);
      expect(store.messages.suggestAddresses('_').map((m) => m.address), [
        'per_cent@x.example',
      ]);
      expect(store.messages.suggestAddresses('  '), isEmpty);
      // Read once while writing a message, in the same order.
      expect(store.messages.suggestionCandidates().map((m) => m.address), [
        'carol@x.example',
        'caroline@x.example',
        'per_cent@x.example',
      ]);
      expect(store.messages.suggestionCandidates(limit: 1), hasLength(1));
    });
  });

  group('folder rules', () {
    late Account account;
    late StoredMailbox receipts;
    setUp(() {
      account = temp.addAccount();
      receipts = store.mailboxes
          .replaceAll(account.id, [folder('INBOX'), folder('Receipts')])
          .firstWhere((b) => !b.isInbox);
    });

    test('add, list, normalise and remove', () {
      final now = DateTime.utc(2026, 10, 22, 12);
      final rule = store.folderRules.add(
        accountId: account.id,
        mailboxId: receipts.id,
        field: RuleField.fromDomain,
        value: ' @Shop.Example ',
        now: now,
      );
      expect(rule.value, 'shop.example');
      expect(rule.appliesFrom, now);
      final existing = store.folderRules.add(
        accountId: account.id,
        mailboxId: receipts.id,
        field: RuleField.subject,
        value: 'Your Receipt',
        includeExisting: true,
      );
      expect(existing.value, 'your receipt');
      expect(
        existing.appliesFrom,
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      );
      expect(store.folderRules.forAccount(account.id).map((r) => r.id), [
        rule.id,
        existing.id,
      ]);
      expect(store.folderRules.forMailbox(receipts.id), hasLength(2));
      store.folderRules.remove(rule.id);
      expect(store.folderRules.forAccount(account.id).single.id, existing.id);
    });

    group('a removed rule put back', () {
      final added = DateTime.utc(2027, 3, 1);
      final undone = DateTime.utc(2027, 3, 2);
      FolderRule add(String value) => store.folderRules.add(
        accountId: account.id,
        mailboxId: receipts.id,
        field: RuleField.subject,
        value: value,
        now: added,
      );
      List<String> values() => [
        for (final r in store.folderRules.forAccount(account.id)) r.value,
      ];

      test('has its old place and mail, and is newer than the removal', () {
        final first = add('first');
        add('second');
        store.folderRules.remove(first.id);
        final back = store.folderRules.restore(first, now: undone);
        expect(values(), ['first', 'second']);
        expect(back.appliesFrom, added);
        expect(back.createdAt, undone);
      });

      test('goes last when a newer rule has its id', () {
        final first = add('first');
        store.folderRules.remove(first.id);
        expect(add('second').id, first.id, reason: 'the id is used again');
        store.folderRules.restore(first);
        expect(values(), ['second', 'first']);
      });

      test('is refused when its folder is gone', () {
        final rule = add('first');
        store.folderRules.remove(rule.id);
        store.mailboxes.replaceAll(account.id, [folder('INBOX')]);
        expect(() => store.folderRules.restore(rule), throwsArgumentError);
      });
    });

    test('values are checked', () {
      void add(RuleField field, String value) => store.folderRules.add(
        accountId: account.id,
        mailboxId: receipts.id,
        field: field,
        value: value,
      );
      expect(() => add(RuleField.subject, '   '), throwsArgumentError);
      expect(
        () => add(RuleField.fromAddress, 'no-at-sign'),
        throwsArgumentError,
      );
      expect(
        () => add(RuleField.toAddress, 'a b@x.example'),
        throwsArgumentError,
      );
      expect(() => add(RuleField.fromDomain, 'localhost'), throwsArgumentError);
      expect(() => add(RuleField.subject, 'x' * 321), throwsArgumentError);
    });

    test('a rule must point at a folder of the same account', () {
      final other = temp.addAccount('bob@citusmail.test');
      expect(
        () => store.folderRules.add(
          accountId: other.id,
          mailboxId: receipts.id,
          field: RuleField.subject,
          value: 'x',
        ),
        throwsArgumentError,
      );
    });

    test('a rule goes when its folder disappears from the server', () {
      store.folderRules.add(
        accountId: account.id,
        mailboxId: receipts.id,
        field: RuleField.subject,
        value: 'x',
      );
      store.mailboxes.replaceAll(account.id, [folder('INBOX')]);
      expect(store.folderRules.forAccount(account.id), isEmpty);
    });

    test('moves are remembered per account', () {
      store.folderRules.recordMoved(account.id, 'm1@x');
      store.folderRules.recordMoved(account.id, 'm1@x');
      expect(store.folderRules.wasMoved(account.id, 'm1@x'), isTrue);
      expect(store.folderRules.wasMoved(account.id, 'm2@x'), isFalse);
    });
  });

  group('unsubscriptions', () {
    late Account account;
    late StoredMailbox inbox;
    setUp(() {
      account = temp.addAccount();
      inbox = store.mailboxes.replaceAll(account.id, [folder('INBOX')]).single;
    });

    test('record, replace, find and remove', () {
      expect(
        Unsubscription.listKeyOf(listId: 'Weekly.Shop.Example'),
        'list:weekly.shop.example',
      );
      expect(
        Unsubscription.listKeyOf(fromAddress: 'News@Shop.example'),
        'from:news@shop.example',
      );
      expect(Unsubscription.listKeyOf(), isNull);

      store.unsubscriptions.record(
        accountId: account.id,
        listKey: 'list:weekly.shop.example',
        listName: 'Shop Weekly',
        kind: UnsubscribeKind.webPage,
        now: DateTime.utc(2026, 10, 1),
      );
      final later = store.unsubscriptions.record(
        accountId: account.id,
        listKey: 'list:weekly.shop.example',
        listName: 'Shop Weekly',
        kind: UnsubscribeKind.oneClick,
        now: DateTime.utc(2026, 10, 2),
      );
      expect(later.kind, UnsubscribeKind.oneClick);
      expect(later.at, DateTime.utc(2026, 10, 2));
      expect(store.unsubscriptions.forAccount(account.id), hasLength(1));
      expect(
        store.unsubscriptions.find(account.id, 'list:weekly.shop.example')?.id,
        later.id,
      );
      expect(store.unsubscriptions.find(account.id, 'list:other'), isNull);
      store.unsubscriptions.remove(later.id);
      expect(store.unsubscriptions.forAccount(account.id), isEmpty);
    });

    test('inbox mail from one list or one sender', () {
      MessageSummary from(int uid, String address, {String? listId}) =>
          MessageSummary(
            uid: uid,
            receivedAt: DateTime.utc(2026, 1, uid),
            from: MailAddress(
              localPart: address.split('@').first,
              domain: address.split('@').last,
            ),
            listId: listId,
          );
      store.messages.upsertSummaries(inbox.id, [
        from(1, 'news@shop.example', listId: 'weekly.shop.example'),
        from(2, 'deals@shop.example', listId: 'weekly.shop.example'),
        from(3, 'news@shop.example'),
        from(4, 'carol@x.example'),
      ]);
      expect(
        store.messages
            .inboxFromList(account.id, listId: 'Weekly.Shop.Example')
            .map((m) => m.uid),
        [2, 1],
      );
      expect(
        store.messages
            .inboxFromList(account.id, fromAddress: 'NEWS@shop.example')
            .map((m) => m.uid),
        [3, 1],
      );
      expect(store.messages.inboxFromList(account.id), isEmpty);
    });

    test('inbox mail from a domain and its subdomains', () {
      MessageSummary from(int uid, String address) => MessageSummary(
        uid: uid,
        receivedAt: DateTime.utc(2026, 1, uid),
        from: MailAddress(
          localPart: address.split('@').first,
          domain: address.split('@').last,
        ),
      );
      store.messages.upsertSummaries(inbox.id, [
        from(1, 'news@Shop.Example'),
        from(2, 'x@mail.shop.example'),
        from(3, 'x@evilshop.example'),
        from(4, 'x@shop.example.org'),
      ]);
      expect(
        store.messages
            .inboxFromDomain(account.id, 'shop.example')
            .map((m) => m.uid),
        [2, 1],
      );
      expect(store.messages.inboxFromDomain(account.id, '%'), isEmpty);
    });

    test('inbox mail from a domain is one range of an index', () {
      final plan = [
        for (final row in store.database.select(
          'EXPLAIN QUERY PLAN SELECT m.id FROM messages m '
          'WHERE m.mailbox_id = ? '
          'AND m.from_domain_reversed >= ? AND m.from_domain_reversed < ? '
          'ORDER BY m.received_at DESC, m.id DESC LIMIT ?',
          [inbox.id.value, 'elpmaxe.pohs.', 'elpmaxe.pohs/', 2000],
        ))
          row['detail'] as String,
      ];
      expect(
        plan.join('\n'),
        contains(
          'messages_by_mailbox_domain (mailbox_id=? AND '
          'from_domain_reversed>? AND from_domain_reversed<?)',
        ),
      );
    });
  });

  group('blocked senders', () {
    test('block, match and unblock', () {
      final address = store.blocks.block(
        BlockKind.address,
        ' News@Shop.Example ',
        now: DateTime.utc(2026, 10, 1),
      );
      expect(address.value, 'news@shop.example');
      final again = store.blocks.block(BlockKind.address, 'news@shop.example');
      expect(again.id, address.id);
      expect(again.since, DateTime.utc(2026, 10, 1), reason: 'keeps the date');

      final domain = store.blocks.block(BlockKind.domain, 'spam.example');
      expect(store.blocks.all(), hasLength(2));

      expect(store.blocks.matching('NEWS@shop.example')?.id, address.id);
      expect(store.blocks.matching('other@shop.example'), isNull);
      expect(store.blocks.matching('x@spam.example')?.id, domain.id);
      expect(store.blocks.matching('x@mail.spam.example')?.id, domain.id);
      expect(store.blocks.matching('x@notspam.example'), isNull);
      expect(store.blocks.matching('x@spam.example.org'), isNull);
      expect(store.blocks.matching(null), isNull);
      expect(store.blocks.matching('no-at-sign'), isNull);

      expect(domain.matches('a@b.spam.example'), isTrue);
      expect(domain.matches('a@spam.example.org'), isFalse);
      expect(address.matches('News@Shop.example'), isTrue);

      store.blocks.unblock(address.id);
      expect(store.blocks.matching('news@shop.example'), isNull);
    });

    test('invalid values are refused', () {
      for (final (kind, value) in [
        (BlockKind.address, 'not an address'),
        (BlockKind.address, '@shop.example'),
        (BlockKind.domain, 'shop'),
        (BlockKind.domain, 'a@shop.example'),
        (BlockKind.domain, ''),
      ]) {
        expect(
          () => store.blocks.block(kind, value),
          throwsArgumentError,
          reason: value,
        );
      }
    });
  });

  group('image senders', () {
    test('allow, check and remove', () {
      final a = store.imageSenders.allow(' News@Shop.Example ');
      expect(a.address, 'news@shop.example');
      expect(store.imageSenders.allow('news@shop.example').id, a.id);
      expect(store.imageSenders.isAllowed('NEWS@shop.example'), isTrue);
      expect(store.imageSenders.isAllowed('other@shop.example'), isFalse);
      expect(store.imageSenders.isAllowed(null), isFalse);
      expect(store.imageSenders.all(), hasLength(1));
      expect(() => store.imageSenders.allow('nope'), throwsArgumentError);
      store.imageSenders.remove(a.id);
      expect(store.imageSenders.isAllowed('news@shop.example'), isFalse);
    });
  });

  group('read receipts', () {
    late Account account;
    late StoredMailbox inbox;
    setUp(() {
      account = temp.addAccount();
      inbox = store.mailboxes.replaceAll(account.id, [folder('INBOX')]).single;
    });

    test('only messages that asked get receipts; a later one replaces', () {
      expect(
        store.receipts.record(
          account.id,
          'x@a',
          recipient: 'bob@b.example',
          disposition: 'displayed',
        ),
        isFalse,
        reason: 'never asked',
      );
      store.receipts.requested(account.id, 'x@a');
      expect(store.receipts.wasRequested(account.id, 'x@a'), isTrue);
      store.receipts.record(
        account.id,
        'x@a',
        recipient: 'Bob@B.example',
        disposition: 'processed',
        at: DateTime.utc(2026, 10, 1),
      );
      store.receipts.record(
        account.id,
        'x@a',
        recipient: 'bob@b.example',
        disposition: 'displayed',
        at: DateTime.utc(2026, 10, 2),
      );
      store.receipts.record(
        account.id,
        'x@a',
        recipient: 'carol@c.example',
        disposition: 'displayed',
        at: DateTime.utc(2026, 10, 3),
      );
      final got = store.receipts.forMessage(account.id, 'x@a');
      expect(got.map((r) => (r.recipient, r.disposition)), [
        ('bob@b.example', 'displayed'),
        ('carol@c.example', 'displayed'),
      ]);
      expect(store.receipts.forMessage(account.id, 'other@a'), isEmpty);
    });

    test('incoming reports are found by Content-Type, once', () {
      store.messages.upsertSummaries(inbox.id, [
        MessageSummary(
          uid: 1,
          receivedAt: DateTime.utc(2026, 10, 1),
          headers: const {
            'content-type': [
              'multipart/report; report-type=disposition-notification; boundary="b"',
            ],
          },
        ),
        MessageSummary(
          uid: 2,
          receivedAt: DateTime.utc(2026, 10, 2),
          headers: const {
            'content-type': ['multipart/report; report-type=delivery-status'],
          },
        ),
        MessageSummary(uid: 3, receivedAt: DateTime.utc(2026, 10, 3)),
      ]);
      final reports = store.receipts.unreadReports(inbox.id);
      expect(reports, [store.messages.byUid(inbox.id, 1)!.id]);
      store.receipts.markReportRead(reports.single);
      expect(store.receipts.unreadReports(inbox.id), isEmpty);
    });

    test('an older receipt read later does not replace a newer one', () {
      store.receipts.requested(account.id, 'x@a');
      store.receipts.record(
        account.id,
        'x@a',
        recipient: 'bob@b.example',
        disposition: 'displayed',
        at: DateTime.utc(2026, 10, 2),
      );
      store.receipts.record(
        account.id,
        'x@a',
        recipient: 'bob@b.example',
        disposition: 'processed',
        at: DateTime.utc(2026, 10, 1),
      );
      final got = store.receipts.forMessage(account.id, 'x@a').single;
      expect(got.disposition, 'displayed');
      expect(got.displayed, isTrue);
    });

    test('reports are linked to receipts, and can be read again', () {
      store.receipts.linkReport(
        account.id,
        'x@a',
        recipient: 'Bob@B.example',
        reportId: MessageId(7),
      );
      expect(store.receipts.reportFor(account.id, 'x@a', 'bob@b.example'), 7);
      expect(
        store.receipts.reportFor(account.id, 'x@a', 'carol@c.example'),
        isNull,
      );
      for (var i = 0; i < ReceiptRepository.maxLinks + 5; i++) {
        store.receipts.linkReport(
          account.id,
          'm$i@a',
          recipient: 'bob@b.example',
          reportId: MessageId(i),
        );
      }
      expect(
        store.receipts.reportFor(account.id, 'x@a', 'bob@b.example'),
        isNull,
        reason: 'the oldest go',
      );
      expect(
        store.receipts.reportFor(account.id, 'm504@a', 'bob@b.example'),
        504,
      );

      store.messages.upsertSummaries(inbox.id, [
        MessageSummary(
          uid: 1,
          receivedAt: DateTime.utc(2026, 10, 1),
          headers: const {
            'content-type': [
              'multipart/report; report-type=disposition-notification; boundary="b"',
            ],
          },
        ),
      ]);
      final id = store.receipts.unreadReports(inbox.id).single;
      store.receipts.markReportRead(id);
      store.receipts.rereadReports(inbox.id);
      expect(store.receipts.unreadReports(inbox.id), [id]);
    });

    test('receipts stay out of Notifications, but not the Inbox folder', () {
      MessageSummary report(int uid, String type) => MessageSummary(
        uid: uid,
        subject: 'Read: Plans',
        receivedAt: DateTime.utc(2026, 10, 1, uid),
        category: MessageCategory.notifications,
        headers: {
          'content-type': [type],
        },
      );
      store.messages.upsertSummaries(inbox.id, [
        report(
          1,
          'multipart/report; report-type=disposition-notification;\r\n boundary="b"',
        ),
        // A bounce is a report too, but not a receipt.
        report(2, 'multipart/report; report-type=delivery-status'),
        summary(
          3,
          category: MessageCategory.notifications,
          at: DateTime.utc(2026, 10, 1, 3),
        ),
        // Pinned by the user: stays pinned.
        MessageSummary(
          uid: 4,
          receivedAt: DateTime.utc(2026, 10, 1, 4),
          category: MessageCategory.notifications,
          flags: MessageFlags.fromImap([r'\Flagged']),
          headers: const {
            'content-type': [
              'multipart/report; report-type=disposition-notification',
            ],
          },
        ),
      ]);
      final notifications = store.messages.list(
        const MessageQuery.smart(SmartSection.notifications),
      );
      expect(notifications.map((m) => m.uid), [3, 2]);
      final counts = store.messages.sectionCounts();
      expect(counts[SmartSection.notifications]!.total, 2);
      expect(counts[SmartSection.notifications]!.unread, 2);
      expect(counts[SmartSection.pinned]!.total, 1);
      expect(
        store.messages
            .list(const MessageQuery.smart(SmartSection.pinned))
            .map((m) => m.uid),
        [4],
      );
      expect(
        store.messages.list(const MessageQuery.inbox()).map((m) => m.uid),
        [4, 3, 2, 1],
      );
      final plan = store.messages
          .debugQueryPlan(
            const MessageQuery.smart(SmartSection.notifications),
            mailboxId: inbox.id,
          )
          .join(' | ');
      expect(plan, contains('messages_by_section'), reason: plan);
      expect(plan, isNot(contains('TEMP B-TREE')), reason: plan);
    });
  });

  group('subscription candidates', () {
    test('subject words, any case; not own, trash or junk', () {
      final account = temp.addAccount();
      final boxes = store.mailboxes.replaceAll(account.id, [
        folder('INBOX'),
        folder('Sent', use: 'Sent'),
        folder('Trash', use: 'Trash'),
        folder('Archive', use: 'Archive'),
      ]);
      MailboxId id(String name) =>
          boxes.firstWhere((b) => b.encodedName == name).id;
      store.messages.upsertSummaries(id('INBOX'), [
        summary(1, subject: 'Your Netflix RECEIPT'),
        summary(2, subject: 'Lunch?'),
        summary(
          3,
          subject: 'Renewal notice',
          category: MessageCategory.newsletters,
        ),
        summary(4, subject: 'Old receipt', at: DateTime.utc(2020)),
      ]);
      store.messages.upsertSummaries(id('Archive'), [
        summary(5, subject: 'Subscription renewed'),
      ]);
      store.messages.upsertSummaries(id('Sent'), [
        summary(6, subject: 'Re: your receipt'),
      ]);
      store.messages.upsertSummaries(id('Trash'), [
        summary(7, subject: 'Invoice 7'),
      ]);
      final found = store.messages.withSubjectWords([
        'receipt',
        'renew',
        'invoice',
      ], since: DateTime.utc(2025));
      // Newsletters too: bills often come with offers.
      expect(found.map((m) => m.subject), [
        'Subscription renewed',
        'Renewal notice',
        'Your Netflix RECEIPT',
      ]);
    });

    test('or words of the preview', () {
      final account = temp.addAccount();
      final boxes = store.mailboxes.replaceAll(account.id, [folder('INBOX')]);
      MessageSummary withPreview(int uid, String subject, String snippet) =>
          MessageSummary(
            uid: uid,
            subject: subject,
            receivedAt: DateTime.utc(2026, 10, 1).add(Duration(minutes: uid)),
            snippet: snippet,
            from: const MailAddress(localPart: 'hi', domain: 'x.example'),
          );
      store.messages.upsertSummaries(boxes.single.id, [
        withPreview(
          1,
          'Welcome aboard, plusplan member!',
          "Your free trial has ended, and you're now a paid plusplan member.",
        ),
        withPreview(2, 'Lunch?', 'Shall we meet at noon?'),
        withPreview(3, 'Your receipt', 'Thanks'),
      ]);
      final found = store.messages.withSubjectWords(
        ['receipt'],
        since: DateTime.utc(2025),
        snippetWords: ['now a paid'],
      );
      expect(found.map((m) => m.subject), [
        'Your receipt',
        'Welcome aboard, plusplan member!',
      ]);
    });
  });

  group('sender cleanup', () {
    test(
      'received mail with its unsubscribe header; who the user wrote to',
      () {
        final account = temp.addAccount();
        final boxes = store.mailboxes.replaceAll(account.id, [
          folder('INBOX'),
          folder('Sent', use: 'Sent'),
          folder('Drafts', use: 'Drafts'),
          folder('Junk', use: 'Junk'),
          folder('Archive', use: 'Archive'),
        ]);
        MailboxId id(String name) =>
            boxes.firstWhere((b) => b.encodedName == name).id;
        store.messages.upsertSummaries(id('INBOX'), [
          MessageSummary(
            uid: 1,
            subject: 'Weekly deals',
            receivedAt: DateTime.utc(2026, 10, 2),
            from: const MailAddress(localPart: 'news', domain: 'shop.example'),
            headers: const {
              'list-unsubscribe': ['<https://shop.example/u/1>'],
            },
          ),
          summary(2, subject: 'Lunch?'),
          summary(3, subject: 'Too old', at: DateTime.utc(2025, 1)),
        ]);
        store.messages.upsertSummaries(id('Archive'), [summary(4)]);
        store.messages.upsertSummaries(id('Junk'), [summary(5)]);
        store.messages.upsertSummaries(id('Drafts'), [summary(6)]);
        store.messages.upsertSummaries(id('Sent'), [
          MessageSummary(
            uid: 7,
            receivedAt: DateTime.utc(2026, 10, 3),
            from: const MailAddress(localPart: 'me', domain: 'x.example'),
            to: const [MailAddress(localPart: 'Carol', domain: 'X.example')],
            cc: const [MailAddress(localPart: 'dave', domain: 'x.example')],
          ),
        ]);

        final found = store.messages.receivedSince(DateTime.utc(2026, 9));
        expect(found.map((f) => f.message.subject), [
          'Weekly deals',
          'Message 4',
          'Lunch?',
        ]);
        expect(found.map((f) => f.unsubscribe), [true, false, false]);
        expect(store.messages.writtenTo(), {
          'carol@x.example',
          'dave@x.example',
        });
      },
    );
  });

  group('sender totals', () {
    test('per address (any case): counts, opened, newest, unsubscribe', () {
      final account = temp.addAccount();
      final boxes = store.mailboxes.replaceAll(account.id, [
        folder('INBOX'),
        folder('Sent', use: 'Sent'),
        folder('Junk', use: 'Junk'),
        folder('Archive', use: 'Archive'),
      ]);
      MailboxId id(String name) =>
          boxes.firstWhere((b) => b.encodedName == name).id;
      MailAddress shop(String name, [String address = 'news@shop.example']) =>
          MailAddress(
            displayName: name,
            localPart: address.split('@').first,
            domain: address.split('@').last,
          );
      store.messages.upsertSummaries(id('INBOX'), [
        MessageSummary(
          uid: 1,
          subject: 'Weekly deals',
          receivedAt: DateTime.utc(2026, 10, 2),
          from: shop('Shop News'),
          category: MessageCategory.newsletters,
          headers: const {
            'list-unsubscribe': ['<https://shop.example/u/1>'],
          },
        ),
        MessageSummary(
          uid: 2,
          subject: 'Deals again',
          receivedAt: DateTime.utc(2026, 10, 5),
          from: shop('Shop', 'News@Shop.example'),
          category: MessageCategory.newsletters,
          flags: MessageFlags.fromImap([r'\Seen']),
        ),
        MessageSummary(
          uid: 3,
          subject: 'Sale',
          receivedAt: DateTime.utc(2026, 10, 1),
          from: shop('Shop News'),
          category: MessageCategory.notifications,
          flags: MessageFlags.fromImap([r'\Seen']),
          headers: const {
            'list-unsubscribe': ['<https://shop.example/u/3>'],
          },
        ),
        summary(4, subject: 'Lunch?'),
        summary(5, subject: 'Too old', at: DateTime.utc(2025, 1)),
      ]);
      store.messages.upsertSummaries(id('Archive'), [summary(6)]);
      store.messages.upsertSummaries(id('Junk'), [summary(7)]);
      store.messages.upsertSummaries(id('Sent'), [
        MessageSummary(
          uid: 8,
          receivedAt: DateTime.utc(2026, 10, 3),
          from: const MailAddress(localPart: 'me', domain: 'x.example'),
          to: const [MailAddress(localPart: 'carol', domain: 'x.example')],
        ),
      ]);
      final inbox = id('INBOX');
      MessageId uid(int u, [MailboxId? box]) =>
          store.messages.byUid(box ?? inbox, u)!.id;

      final stats = store.messages.senderStats(DateTime.utc(2026, 9));
      expect(stats.map((s) => s.from.address), [
        'News@Shop.example', // as the newest message spelt it
        'sender6@x.example',
        'sender4@x.example',
      ]);
      final news = stats.first;
      expect(news.from.displayName, 'Shop News', reason: 'the name used most');
      expect(news.count, 3);
      expect(news.opened, 2);
      expect(news.newsletters, 2);
      expect(news.notifications, 1);
      expect(news.last, DateTime.utc(2026, 10, 5));
      expect(news.newestId, uid(2));
      expect(news.unsubscribeId, uid(1), reason: 'the newest with the header');
      expect(news.unsubscribeAt, DateTime.utc(2026, 10, 2));
      final lunch = stats.last;
      expect(lunch.count, 1);
      expect(lunch.opened, 0);
      expect(lunch.newestId, uid(4));
      expect(lunch.unsubscribeId, isNull);
      expect(lunch.from.displayName, 'Sender 4');
    });

    test('mail in every folder, pinned mail not counted, and none once in '
        'Trash', () {
      final account = temp.addAccount();
      final boxes = store.mailboxes.replaceAll(account.id, [
        folder('INBOX'),
        folder('Archive', use: 'Archive'),
        folder('Receipts'),
        folder('Trash', use: 'Trash'),
        folder('Junk', use: 'Junk'),
      ]);
      MailboxId id(String name) =>
          boxes.firstWhere((b) => b.encodedName == name).id;
      const shop = MailAddress(
        displayName: 'Shop',
        localPart: 'news',
        domain: 'shop.example',
      );
      MessageSummary mail(int uid, String subject, {bool pinned = false}) =>
          MessageSummary(
            uid: uid,
            subject: subject,
            receivedAt: DateTime.utc(2026, 10, uid),
            from: shop,
            flags: pinned
                ? MessageFlags.fromImap([r'\Flagged'])
                : MessageFlags.none,
          );
      store.messages.upsertSummaries(id('INBOX'), [
        mail(1, 'Weekly deals'),
        mail(2, 'Your order', pinned: true),
        summary(9, subject: 'Lunch?'),
      ]);
      store.messages.upsertSummaries(id('Archive'), [mail(3, 'Old deals')]);
      store.messages.upsertSummaries(id('Receipts'), [mail(4, 'Receipt')]);
      store.messages.upsertSummaries(id('Junk'), [mail(5, 'Spammy')]);
      store.messages.upsertSummaries(id('Trash'), [mail(6, 'Gone')]);

      expect(
        store.messages
            .receivedFrom(['NEWS@shop.example'])
            .map((m) => m.subject),
        ['Receipt', 'Old deals', 'Your order', 'Weekly deals'],
        reason: 'every folder but Trash and Junk, any case',
      );
      final news = store.messages
          .senderStats(DateTime.utc(2026, 9))
          .firstWhere((s) => s.from.address == 'news@shop.example');
      expect(news.count, 3, reason: 'the pinned one is not counted');

      // Delete all: everything but the pinned one is in Trash (as after
      // the next sync).
      store.messages
        ..removeUids(id('INBOX'), [1])
        ..removeUids(id('Archive'), [3])
        ..removeUids(id('Receipts'), [4])
        ..upsertSummaries(id('Trash'), [
          mail(11, 'Weekly deals'),
          mail(13, 'Old deals'),
          mail(14, 'Receipt'),
        ]);
      expect(
        store.messages
            .senderStats(DateTime.utc(2026, 9))
            .map((s) => s.from.address),
        ['sender9@x.example'],
        reason: 'only pinned mail is left from the shop',
      );
    });

    test('Gmail: each message once, and the copies of a message', () {
      final account = temp.addAccount();
      final other = temp.addAccount('bob@citusmail.test');
      final boxes = store.mailboxes.replaceAll(account.id, [
        folder('INBOX'),
        folder('[Gmail]/All Mail', use: 'All'),
        folder('[Gmail]/Starred', use: 'Flagged'),
        folder('[Gmail]/Trash', use: 'Trash'),
      ]);
      final otherInbox = store.mailboxes.replaceAll(other.id, [
        folder('INBOX'),
      ]).single;
      MailboxId id(String name) =>
          boxes.firstWhere((b) => b.encodedName == name).id;
      MessageSummary mail(int uid, String messageId, String subject) =>
          MessageSummary(
            uid: uid,
            subject: subject,
            messageId: messageId,
            receivedAt: DateTime.utc(2026, 10, uid),
            from: const MailAddress(localPart: 'news', domain: 'shop.example'),
          );
      store.messages
        ..upsertSummaries(id('INBOX'), [mail(1, 'a@shop', 'In the inbox')])
        ..upsertSummaries(id('[Gmail]/All Mail'), [
          mail(2, 'a@shop', 'In the inbox'),
          mail(3, 'b@shop', 'Archived'),
        ])
        ..upsertSummaries(id('[Gmail]/Starred'), [
          mail(4, 'a@shop', 'In the inbox'),
        ])
        ..upsertSummaries(otherInbox.id, [mail(5, 'a@shop', 'For Bob too')]);

      final found = store.messages.receivedFrom(['news@shop.example']);
      expect(
        [for (final m in found) (m.mailboxId, m.subject)],
        [
          (otherInbox.id, 'For Bob too'),
          (id('[Gmail]/All Mail'), 'Archived'),
          (id('INBOX'), 'In the inbox'),
        ],
        reason: 'the original, not its copies; per account',
      );

      final inboxed = store.messages.byUid(id('INBOX'), 1)!;
      expect(
        [
          for (final c in store.messages.copiesOf([inboxed])) c.mailboxId,
        ]..sort(),
        [id('[Gmail]/All Mail'), id('[Gmail]/Starred')],
        reason: 'not the message itself, nor another account\'s',
      );
      final archived = store.messages.byUid(id('[Gmail]/All Mail'), 3)!;
      expect(store.messages.copiesOf([archived]), isEmpty);
    });
  });

  group('privacy report candidates', () {
    test('received since a date, not own mail, only downloaded listed', () {
      final account = temp.addAccount();
      final boxes = store.mailboxes.replaceAll(account.id, [
        folder('INBOX'),
        folder('Sent', use: 'Sent'),
        folder('Junk', use: 'Junk'),
      ]);
      MailboxId id(String name) =>
          boxes.firstWhere((b) => b.encodedName == name).id;
      store.messages.upsertSummaries(id('INBOX'), [
        summary(1, subject: 'Weekly deals', at: DateTime.utc(2026, 10, 30)),
        summary(2, subject: 'Not opened yet', at: DateTime.utc(2026, 10, 31)),
        summary(3, subject: 'Last year', at: DateTime.utc(2025, 10, 30)),
        summary(4, subject: 'Newest', at: DateTime.utc(2026, 11, 2)),
      ]);
      store.messages.upsertSummaries(id('Junk'), [
        summary(5, subject: 'You won', at: DateTime.utc(2026, 11, 1)),
      ]);
      store.messages.upsertSummaries(id('Sent'), [
        summary(6, subject: 'My reply', at: DateTime.utc(2026, 11, 1)),
      ]);
      void download(String mailbox, int uid) => store.messages.saveBody(
        store.messages.byUid(id(mailbox), uid)!.id,
        Uint8List.fromList(utf8.encode('Subject: x\r\n\r\nbody')),
        searchableText: 'body',
      );
      download('INBOX', 1);
      download('INBOX', 3);
      download('INBOX', 4);
      download('Junk', 5);
      download('Sent', 6);

      final found = store.messages.downloadedSince(DateTime.utc(2026, 10, 1));
      expect(found.received, 4);
      expect(found.downloaded.map((m) => m.subject), [
        'Newest',
        'You won',
        'Weekly deals',
      ]);
      expect(
        store.messages
            .downloadedSince(DateTime.utc(2026, 10, 1), limit: 1)
            .downloaded
            .map((m) => m.subject),
        ['Newest'],
      );
    });
  });

  group('settings', () {
    test('read, write, overwrite, delete, and persist', () {
      expect(store.settings.read('k'), isNull);
      store.settings
        ..write('k', 'one')
        ..write('k', 'two');
      temp.reopen();
      store = temp.store;
      expect(store.settings.read('k'), 'two');
      store.settings.delete('k');
      expect(store.settings.read('k'), isNull);
    });
  });
}
