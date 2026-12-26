// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:mail_store/mail_store.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

import 'support/temp_store.dart';

const secretSubject = 'TOP-SECRET-SUBJECT-4f8a2c';
const secretBody = 'confidential-body-text-91be7d';

bool fileContains(String path, String text) {
  final file = File(path);
  if (!file.existsSync()) return false;
  return latin1.decode(file.readAsBytesSync()).contains(text) ||
      utf8.decode(file.readAsBytesSync(), allowMalformed: true).contains(text);
}

void main() {
  late TempStore temp;
  setUp(() => temp = TempStore.create());
  tearDown(() => temp.dispose());

  void storeSecrets() {
    final account = temp.addAccount();
    final mailbox =
        temp.store.mailboxes.replaceAll(account.id, []).firstOrNull ??
        (() {
          temp.store.database.execute(
            "INSERT INTO mailboxes (account_id, encoded_name, name) VALUES (?, 'INBOX', 'INBOX')",
            [account.id],
          );
          return temp.store.mailboxes.inbox(account.id)!;
        })();
    temp.store.messages.upsertSummaries(mailbox.id, [
      MessageSummary(
        uid: 1,
        receivedAt: DateTime.utc(2026),
        subject: secretSubject,
      ),
    ]);
    final id = temp.store.messages.byUid(mailbox.id, 1)!.id;
    temp.store.messages.saveBody(
      id,
      Uint8List.fromList(utf8.encode('Subject: x\r\n\r\n$secretBody')),
      searchableText: secretBody,
    );
  }

  group('encryption on disk', () {
    test('no plaintext in the database or its WAL file, open or closed', () {
      storeSecrets();
      for (final suffix in ['', '-wal']) {
        expect(
          fileContains('${temp.path}$suffix', secretSubject),
          isFalse,
          reason: 'subject in $suffix',
        );
        expect(
          fileContains('${temp.path}$suffix', secretBody),
          isFalse,
          reason: 'body in $suffix',
        );
        expect(
          fileContains('${temp.path}$suffix', 'CREATE TABLE'),
          isFalse,
          reason: 'schema in $suffix',
        );
      }
      temp.store.close();
      final header = File(temp.path).readAsBytesSync().sublist(0, 16);
      expect(latin1.decode(header), isNot('SQLite format 3\u0000'));
      expect(fileContains(temp.path, secretSubject), isFalse);
      temp.store = MailStore.open(
        temp.path,
        temp.key,
      ); // so dispose() can close it
    });

    test('the right key reopens the data; a wrong key is refused', () {
      storeSecrets();
      temp.reopen();
      expect(temp.store.messages.search(secretSubject), hasLength(1));
      temp.store.close();
      expect(
        () => MailStore.open(temp.path, DatabaseKey.generate()),
        throwsA(isA<WrongKeyException>()),
      );
      temp.store = MailStore.open(temp.path, temp.key);
    });

    test('safe settings are active', () {
      final db = temp.store.database;
      int pragma(String name) =>
          db.select('PRAGMA $name').first.columnAt(0) as int;
      expect(pragma('temp_store'), 2, reason: 'temporary data stays in memory');
      expect(pragma('secure_delete'), 1);
      expect(pragma('foreign_keys'), 1);
      expect(db.select('PRAGMA journal_mode').first.columnAt(0), 'wal');
      expect(db.select('PRAGMA cipher').first.columnAt(0), 'chacha20');
    });

    test('destroy removes the database and its side files', () {
      storeSecrets();
      temp.store.close();
      MailDatabase.destroy(temp.path);
      for (final suffix in ['', '-wal', '-shm']) {
        expect(File('${temp.path}$suffix').existsSync(), isFalse);
      }
      temp.store = MailStore.open(temp.path, temp.key); // fresh, empty
      expect(temp.store.accounts.all(), isEmpty);
    });
  });

  group('DatabaseKey', () {
    test('is 32 random bytes and never printed', () {
      final a = DatabaseKey.generate(), b = DatabaseKey.generate();
      expect(a.bytes, hasLength(32));
      expect(a.hex, matches(RegExp(r'^[0-9a-f]{64}$')));
      expect(a.hex, isNot(b.hex));
      expect(a.toString(), isNot(contains(a.hex)));
      expect(DatabaseKey.fromBytes(a.bytes).hex, a.hex);
    });

    test('rejects wrong sizes', () {
      expect(
        () => DatabaseKey.fromBytes(List.filled(31, 0)),
        throwsArgumentError,
      );
      expect(
        () => DatabaseKey.fromBytes(List.filled(33, 0)),
        throwsArgumentError,
      );
    });
  });

  test('database files and folder are private to the user', () {
    temp.store.database.execute('CREATE TABLE t (x)'); // creates the WAL
    temp.reopen();
    String mode(String path) =>
        (FileStat.statSync(path).mode & 0x1FF).toRadixString(8);
    expect(mode(temp.path), '600');
    expect(mode('${temp.path}-wal'), '600');
    expect(mode(temp.directory.path), '700');
  }, testOn: 'linux || mac-os');

  group('schema migrations', () {
    test('a new database is at the latest schema', () {
      expect(temp.store.database.schemaVersion, schemaMigrations.last.version);
    });

    test('a database from a newer app version is refused, not damaged', () {
      temp.store.database.execute('PRAGMA user_version = 999');
      temp.store.close();
      expect(
        () => MailStore.open(temp.path, temp.key),
        throwsA(isA<DatabaseTooNewException>()),
      );
      final db = MailDatabase.open(
        temp.path,
        temp.key,
        migrations: [
          ...schemaMigrations,
          for (var v = schemaMigrations.last.version + 1; v <= 999; v++)
            Migration(v, const []),
        ],
      );
      expect(db.schemaVersion, 999);
      db.execute('PRAGMA user_version = ${schemaMigrations.last.version}');
      db.close();
      temp.store = MailStore.open(temp.path, temp.key);
    });

    MailDatabase openAt(int version) {
      temp.store.close();
      MailDatabase.destroy(temp.path);
      final db = MailDatabase.open(
        temp.path,
        temp.key,
        migrations: schemaMigrations.sublist(0, version),
      );
      db
        ..execute(
          'INSERT INTO accounts (id, email, username, imap_host, imap_port, imap_security, smtp_host, smtp_port, smtp_security, created_at) '
          "VALUES (1, 'a@citusmail.test', 'a', 'h', 993, 'implicitTls', 'h', 465, 'implicitTls', 0)",
        )
        ..execute(
          "INSERT INTO mailboxes (id, account_id, encoded_name, name) VALUES (1, 1, 'INBOX', 'INBOX')",
        );
      return db;
    }

    List<List<Object?>> categories() => temp.store.database
        .select(
          'SELECT uid, category, category_source FROM messages ORDER BY uid',
        )
        .map((r) => [for (final v in r.values) v])
        .toList();

    test('version 1 categories carry over to the latest schema', () {
      openAt(1)
        ..execute(
          'INSERT INTO messages (mailbox_id, uid, received_at, category, category_source) VALUES '
          "(1, 1, 0, 'newsletters', 'rule'), (1, 2, 0, 'notifications', 'manual')",
        )
        ..close();
      temp.store = MailStore.open(temp.path, temp.key);
      expect(categories(), [
        [1, 'newsletters', 'rule'],
        [2, 'notifications', 'rule'],
      ]);
      expect(
        temp.store.messages.byUid(MailboxId(1), 1)!.category,
        MessageCategory.newsletters,
      );
    });

    test('version 2 "Move to" choices are dropped; rules decide again', () {
      openAt(2)
        ..execute(
          'INSERT INTO messages (mailbox_id, uid, received_at, from_address, category, category_source, auto_category, auto_source) '
          "VALUES (1, 1, 0, 'news@shop.example', 'people', 'manual', 'newsletters', 'rule')",
        )
        ..execute(
          'INSERT INTO category_choices (scope, key, category, updated_at) '
          "VALUES ('sender', 'news@shop.example', 'people', 0)",
        )
        ..close();
      temp.store = MailStore.open(temp.path, temp.key);
      expect(categories(), [
        [1, 'newsletters', 'rule'],
      ]);
      expect(
        temp.store.database.select(
          "SELECT name FROM sqlite_master WHERE name IN ('category_choices', 'messages_by_list_id')",
        ),
        isEmpty,
      );
      expect(temp.store.settings.read('anything'), isNull);
    });

    test('version 5 mail gets its Smart Inbox section', () {
      openAt(5)
        ..execute(
          "INSERT INTO mailboxes (id, account_id, encoded_name, name, special_use) VALUES (2, 1, 'Sent', 'Sent', 'sent')",
        )
        ..execute(
          'INSERT INTO messages (id, mailbox_id, uid, received_at, from_address, category, flags) VALUES '
          "(1, 1, 1, 0, 'a@x', 'newsletters', 0), (2, 1, 2, 0, 'b@x', 'people', 4), "
          "(3, 1, 3, 0, 'friend@x', 'people', 0), (4, 1, 4, 0, 'stranger@x', 'people', 0), "
          "(5, 2, 1, 0, 'me@x', 'people', 1)",
        )
        ..execute(
          "INSERT INTO message_addresses (message_id, kind, position, address) VALUES (5, 'to', 0, 'Friend@x')",
        )
        ..close();
      temp.store = MailStore.open(temp.path, temp.key);
      expect(
        temp.store.database
            .select(
              'SELECT id, section FROM messages WHERE mailbox_id = 1 ORDER BY id',
            )
            .map((r) => r['section']),
        ['newsletters', 'pinned', 'important', 'general'],
      );
    });

    test('version 12 mail keeps its category and section; codes fit', () {
      openAt(12)
        ..execute(
          'INSERT INTO messages (id, mailbox_id, uid, received_at, category, section, flags) VALUES '
          "(1, 1, 1, 0, 'newsletters', 'newsletters', 0), (2, 1, 2, 0, 'people', 'pinned', 4)",
        )
        ..close();
      temp.store = MailStore.open(temp.path, temp.key);
      final db = temp.store.database;
      expect(
        db
            .select('SELECT category, section, code FROM messages ORDER BY id')
            .map((r) => (r['category'], r['section'], r['code'])),
        [('newsletters', 'newsletters', null), ('people', 'pinned', null)],
      );
      db.execute(
        "UPDATE messages SET category = 'codes', section = 'codes', code = '123456' WHERE id = 1",
      );
      expect(
        () => db.execute("UPDATE messages SET category = 'other' WHERE id = 1"),
        throwsA(anything),
      );
      expect(
        db.select(
          "SELECT name FROM sqlite_master WHERE name IN ('messages_by_section', 'messages_unread', 'messages_by_category_date')",
        ),
        hasLength(3),
      );
    });

    test('version 13 mail keeps its section; the Screener fits', () {
      openAt(13)
        ..execute(
          'INSERT INTO messages (id, mailbox_id, uid, received_at, category, section, flags, code) VALUES '
          "(1, 1, 1, 0, 'codes', 'codes', 0, '123456'), (2, 1, 2, 0, 'people', 'important', 0, NULL)",
        )
        ..close();
      temp.store = MailStore.open(temp.path, temp.key);
      final db = temp.store.database;
      expect(
        db
            .select('SELECT section, code FROM messages ORDER BY id')
            .map((r) => (r['section'], r['code'])),
        [('codes', '123456'), ('important', null)],
      );
      db.execute("UPDATE messages SET section = 'screener' WHERE id = 2");
      expect(
        () => db.execute("UPDATE messages SET section = 'other' WHERE id = 1"),
        throwsA(anything),
      );
      expect(
        db.select(
          "SELECT name FROM sqlite_master WHERE name IN ('messages_by_section', 'messages_unread', 'screener_senders')",
        ),
        hasLength(3),
      );
      expect(temp.store.screener.enabled, isFalse);
      expect(temp.store.screener.all(), isEmpty);
    });

    test('version 14 mail keeps its section and order; snoozing fits', () {
      openAt(14)
        ..execute(
          'INSERT INTO messages (id, mailbox_id, uid, received_at, message_id_header, section, flags) VALUES '
          "(1, 1, 1, 1000, 'a@x', 'screener', 0), (2, 1, 2, 2000, 'b@x', 'pinned', 4), "
          "(3, 1, 3, 3000, 'c@x', 'general', 0)",
        )
        ..close();
      temp.store = MailStore.open(temp.path, temp.key);
      final db = temp.store.database;
      expect(
        db
            .select('SELECT section, listed_at FROM messages ORDER BY id')
            .map((r) => (r['section'], r['listed_at'])),
        [('screener', 1000), ('pinned', 2000), ('general', 3000)],
      );
      expect(
        temp.store.messages.list(const MessageQuery.inbox()).map((m) => m.uid),
        [3, 2, 1],
      );
      expect(
        () => db.execute("UPDATE messages SET section = 'other' WHERE id = 1"),
        throwsA(anything),
      );
      expect(
        db.select(
          "SELECT name FROM sqlite_master WHERE name IN ('messages_by_section', "
          "'messages_unread', 'messages_pinned', 'messages_by_mailbox_listed', 'snoozes')",
        ),
        hasLength(5),
      );
      temp.store.snoozes.snooze('c@x', DateTime.utc(2030));
      expect(
        temp.store.messages.byId(MessageId(3))!.section,
        SmartSection.snoozed,
      );
      expect(
        temp.store.messages.list(const MessageQuery.inbox()).map((m) => m.uid),
        [2, 1],
      );
    });

    test('version 15 mail gets its sender domain and references rows', () {
      openAt(15)
        ..execute(
          'INSERT INTO messages (id, mailbox_id, uid, received_at, from_address, thread_references) VALUES '
          "(1, 1, 1, 0, 'Ana@News.Shop.example', '<a@x> <b@x>'), "
          "(2, 1, 2, 0, 'no-at-sign', NULL), (3, 1, 3, 0, NULL, ''), "
          "(4, 1, 4, 0, 'x@y.example', '<a@x>')",
        )
        ..close();
      temp.store = MailStore.open(temp.path, temp.key);
      final db = temp.store.database;
      expect(
        db
            .select('SELECT from_domain FROM messages ORDER BY id')
            .map((r) => r['from_domain']),
        ['news.shop.example', null, null, 'y.example'],
      );
      expect(
        db
            .select(
              'SELECT message_id, ref FROM message_references ORDER BY message_id, ref',
            )
            .map((r) => (r['message_id'], r['ref'])),
        [(1, '<a@x>'), (1, '<b@x>'), (4, '<a@x>')],
      );
      expect(
        db.select(
          "SELECT name FROM sqlite_master WHERE name IN ('messages_by_from_domain', 'message_references_by_ref')",
        ),
        hasLength(2),
      );
      // References go with their message.
      db.execute('DELETE FROM messages WHERE id = 1');
      expect(
        db.select('SELECT count(*) FROM message_references').first.columnAt(0),
        1,
      );
    });

    test('version 16 mail gets its search words, in batches that resume', () {
      openAt(16)
        ..execute(
          'INSERT INTO messages (id, mailbox_id, uid, received_at, subject, from_name, from_address) VALUES '
          "(1, 1, 1, 0, 'Invoice for March', 'Ana', 'ana@shop.example'), "
          "(2, 1, 2, 0, 'Invoice for April', NULL, 'billing@shop.example'), "
          "(3, 1, 3, 0, 'Receipt', NULL, NULL), "
          "(4, 1, 4, 0, 'Parcel delivered', 'Post', NULL)",
        )
        ..close();
      temp.store = MailStore.open(temp.path, temp.key);
      var words = temp.store.searchWords;
      expect(words.hasPending, isTrue);
      expect(words.all(), isEmpty, reason: 'counted later, not while opening');

      // New mail is counted with its batch.
      final db = temp.store.database
        ..execute(
          'INSERT INTO messages (mailbox_id, uid, received_at, subject) '
          "VALUES (1, 5, 0, 'Invoice for May')",
        );
      expect(words.count('invoice'), 0);
      words.addNew();
      expect(words.count('invoice'), 1);

      expect(words.addPending(limit: 2), 2, reason: 'newest first');
      expect(words.count('parcel'), 1);
      expect(words.count('receipt'), 1);
      expect(words.count('invoice'), 1);

      // Mail counted, and mail not counted yet, can go meanwhile.
      db.execute('DELETE FROM messages WHERE id IN (1, 4)');
      expect(words.count('parcel'), 0);

      // Closing the app in between: it carries on.
      temp.reopen();
      words = temp.store.searchWords;
      expect(words.hasPending, isTrue);
      while (words.addPending(limit: 2) > 0) {}
      expect(words.hasPending, isFalse);
      expect(words.addPending(), 0);
      expect(words.all(), {
        'april': 1,
        'billing': 1,
        'example': 1,
        'for': 2,
        'invoice': 2,
        'may': 1,
        'receipt': 1,
        'shop': 1,
      });
      expect(words.correct('invocie')?.words, ['invoice']);
    });

    test('version 19 mail is kept; its vectors are made later', () {
      openAt(19)
        ..execute(
          'INSERT INTO messages (id, mailbox_id, uid, received_at, subject, from_name, snippet) VALUES '
          "(1, 1, 1, 1000, 'Your ticket', 'Rail', 'Train to Graz'), "
          "(2, 1, 2, 2000, 'Parcel delivered', 'Post', 'At your door')",
        )
        ..close();
      temp.store = MailStore.open(temp.path, temp.key);
      final vectors = temp.store.vectors;
      expect(
        temp.store.database
            .select('SELECT count(*) FROM messages')
            .first
            .columnAt(0),
        2,
      );
      // Nothing is made while opening: every email is waiting, newest first.
      expect(vectors.count(model: 'm/1'), 0);
      expect(
        [for (final t in vectors.pending(model: 'm/1')) t.subject],
        ['Parcel delivered', 'Your ticket'],
      );
      vectors.save([
        (
          id: MessageId(2),
          model: 'm/1',
          fromBody: false,
          vector: Int8List.fromList(List.filled(256, 3)),
        ),
      ]);
      expect(
        [for (final t in vectors.pending(model: 'm/1')) t.subject],
        ['Your ticket'],
      );
      // Deleted with the email.
      temp.store.database.execute('DELETE FROM messages WHERE id = 2');
      expect(
        temp.store.database
            .select('SELECT count(*) FROM message_vectors')
            .first
            .columnAt(0),
        0,
      );
    });

    test('version 21 mail gets its reversed sender domain', () {
      openAt(21)
        ..execute(
          'INSERT INTO messages (id, mailbox_id, uid, received_at, from_address, from_domain) VALUES '
          "(1, 1, 1, 0, 'ana@news.shop.example', 'news.shop.example'), "
          "(2, 1, 2, 0, 'bo@shop.example', 'shop.example'), "
          "(3, 1, 3, 0, 'no-at-sign', NULL), "
          "(4, 1, 4, 0, 'cy@shop.example', 'shop.example')",
        )
        ..close();
      temp.store = MailStore.open(temp.path, temp.key);
      final db = temp.store.database;
      expect(
        db
            .select(
              'SELECT id, from_address, from_domain, from_domain_reversed FROM messages ORDER BY id',
            )
            .map((r) => [for (final v in r.values) v]),
        [
          [
            1,
            'ana@news.shop.example',
            'news.shop.example',
            'elpmaxe.pohs.swen.',
          ],
          [2, 'bo@shop.example', 'shop.example', 'elpmaxe.pohs.'],
          [3, 'no-at-sign', null, null],
          [4, 'cy@shop.example', 'shop.example', 'elpmaxe.pohs.'],
        ],
      );
      expect(
        db.select(
          "SELECT name FROM sqlite_master WHERE name = 'messages_by_mailbox_domain'",
        ),
        hasLength(1),
      );
      expect(
        db.select("SELECT name FROM sqlite_temp_master WHERE type = 'table'"),
        isEmpty,
      );
      final account = temp.store.accounts.all().single;
      expect(
        temp.store.messages
            .inboxFromDomain(account.id, 'shop.example')
            .map((m) => m.uid),
        [4, 2, 1],
      );
    });

    test('a failing migration rolls back completely', () {
      temp.store.close();
      final broken = [
        ...schemaMigrations,
        Migration(schemaMigrations.last.version + 1, const [
          'CREATE TABLE half_done (x INTEGER)',
          'THIS IS NOT SQL',
        ]),
      ];
      expect(
        () => MailDatabase.open(temp.path, temp.key, migrations: broken),
        throwsA(isA<MigrationException>()),
      );
      temp.store = MailStore.open(temp.path, temp.key);
      expect(temp.store.database.schemaVersion, schemaMigrations.last.version);
      expect(
        temp.store.database.select(
          "SELECT name FROM sqlite_master WHERE name = 'half_done'",
        ),
        isEmpty,
      );
    });
  });

  group('transactions', () {
    test('an exception rolls everything back', () {
      expect(
        () => temp.store.transaction(() {
          temp.addAccount('a@x.example');
          throw StateError('boom');
        }),
        throwsStateError,
      );
      expect(temp.store.accounts.all(), isEmpty);
    });

    test('an inner failure rolls back only the inner part', () {
      temp.store.transaction(() {
        temp.addAccount('outer@x.example');
        try {
          temp.store.transaction(() {
            temp.addAccount('inner@x.example');
            throw StateError('inner');
          });
        } on StateError {
          // handled
        }
      });
      expect(temp.store.accounts.all().map((a) => a.email), [
        'outer@x.example',
      ]);
    });

    test('accounts keep the order the user gives them', () {
      final a = temp.addAccount('a@x.example');
      final b = temp.addAccount('b@x.example');
      final c = temp.addAccount('c@x.example');
      List<String> order() => [
        for (final x in temp.store.accounts.all()) x.email,
      ];
      expect(order(), ['a@x.example', 'b@x.example', 'c@x.example']);
      temp.store.accounts.reorder([c.id, a.id]);
      expect(order(), ['c@x.example', 'a@x.example', 'b@x.example']);
      // An unknown id is ignored; a new account goes last.
      temp.store.accounts.reorder([b.id, AccountId(999)]);
      temp.addAccount('d@x.example');
      expect(order(), [
        'b@x.example',
        'c@x.example',
        'a@x.example',
        'd@x.example',
      ]);
    });

    test('async work inside a transaction is refused', () {
      expect(
        () => temp.store.transaction(() => Future.value(1)),
        throwsStateError,
      );
    });

    test('after a refused lock the next one takes the lock up front', () {
      final other = sqlite3.open(temp.path)
        ..execute("PRAGMA cipher = 'chacha20'")
        ..execute("PRAGMA hexkey = '${temp.key.hex}'");
      addTearDown(other.close);
      final refused = throwsA(
        isA<SqliteException>().having((e) => e.resultCode, 'resultCode', 5),
      );
      other.execute('BEGIN IMMEDIATE');
      expect(() => temp.store.transaction(() {}), refused);
      other.execute('ROLLBACK');

      temp.store.transaction(() {
        expect(() => other.execute('BEGIN IMMEDIATE'), refused);
      });
    });

    // As SQLite does on a full disk: it ends the transaction by itself.
    void failAfterTransactionEnded() {
      temp.store.database.execute('ROLLBACK');
      throw StateError('first');
    }

    final firstError = throwsA(
      isA<StateError>().having((e) => e.message, 'message', 'first'),
    );

    test('a failing rollback keeps the first error', () {
      expect(
        () => temp.store.transaction(failAfterTransactionEnded),
        firstError,
      );
    });

    test('a failing inner rollback keeps the first error', () {
      expect(
        () => temp.store.transaction(
          () => temp.store.transaction(failAfterTransactionEnded),
        ),
        firstError,
      );
    });
  });
}
