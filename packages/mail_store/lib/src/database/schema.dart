// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import '../repository/section_sql.dart';

/// One schema step. Versions are consecutive from 1; a migration runs in a
/// transaction, so it applies completely or not at all.
final class Migration {
  const Migration(this.version, this.statements);

  final int version;
  final List<String> statements;
}

/// The schema, as a list of migrations. Never edit a released migration:
/// add a new one. The cache can always be rebuilt from the server, but
/// migrations keep the user's local-only data (the outbox).
const List<Migration> schemaMigrations = [
  Migration(1, [
    // Accounts. Passwords are NOT stored here: they live in the system
    // keychain, keyed by account id.
    '''
    CREATE TABLE accounts (
      id INTEGER PRIMARY KEY,
      email TEXT NOT NULL UNIQUE COLLATE NOCASE,
      display_name TEXT,
      username TEXT NOT NULL,
      imap_host TEXT NOT NULL,
      imap_port INTEGER NOT NULL CHECK (imap_port BETWEEN 1 AND 65535),
      imap_security TEXT NOT NULL CHECK (imap_security IN ('implicitTls', 'startTls')),
      smtp_host TEXT NOT NULL,
      smtp_port INTEGER NOT NULL CHECK (smtp_port BETWEEN 1 AND 65535),
      smtp_security TEXT NOT NULL CHECK (smtp_security IN ('implicitTls', 'startTls')),
      sort_order INTEGER NOT NULL DEFAULT 0,
      created_at INTEGER NOT NULL
    ) STRICT''',

    // Folders as the server lists them, with the sync state of each.
    '''
    CREATE TABLE mailboxes (
      id INTEGER PRIMARY KEY,
      account_id INTEGER NOT NULL REFERENCES accounts (id) ON DELETE CASCADE,
      encoded_name TEXT NOT NULL,
      name TEXT NOT NULL,
      delimiter TEXT,
      special_use TEXT,
      selectable INTEGER NOT NULL DEFAULT 1 CHECK (selectable IN (0, 1)),
      uid_validity INTEGER,
      uid_next INTEGER,
      highest_mod_seq INTEGER,
      last_sync_at INTEGER,
      UNIQUE (account_id, encoded_name)
    ) STRICT''',

    // Message summaries (from ENVELOPE and selected headers).
    '''
    CREATE TABLE messages (
      id INTEGER PRIMARY KEY,
      mailbox_id INTEGER NOT NULL REFERENCES mailboxes (id) ON DELETE CASCADE,
      uid INTEGER NOT NULL CHECK (uid > 0),
      message_id_header TEXT,
      in_reply_to TEXT,
      thread_references TEXT,
      subject TEXT,
      from_name TEXT,
      from_address TEXT,
      sent_at INTEGER,
      received_at INTEGER NOT NULL,
      size INTEGER NOT NULL DEFAULT 0,
      flags INTEGER NOT NULL DEFAULT 0,
      keywords TEXT NOT NULL DEFAULT '',
      mod_seq INTEGER,
      has_attachments INTEGER NOT NULL DEFAULT 0 CHECK (has_attachments IN (0, 1)),
      category TEXT NOT NULL DEFAULT 'people' CHECK (category IN ('people', 'newsletters', 'notifications')),
      category_source TEXT NOT NULL DEFAULT 'rule' CHECK (category_source IN ('rule', 'provider', 'manual')),
      snippet TEXT,
      UNIQUE (mailbox_id, uid)
    ) STRICT''',
    'CREATE INDEX messages_by_mailbox_date ON messages (mailbox_id, received_at DESC, id DESC)',
    'CREATE INDEX messages_by_category_date ON messages (category, received_at DESC, id DESC)',
    'CREATE INDEX messages_by_message_id ON messages (message_id_header)',

    '''
    CREATE TABLE message_addresses (
      message_id INTEGER NOT NULL REFERENCES messages (id) ON DELETE CASCADE,
      kind TEXT NOT NULL CHECK (kind IN ('from', 'sender', 'reply_to', 'to', 'cc', 'bcc')),
      position INTEGER NOT NULL,
      name TEXT,
      address TEXT NOT NULL,
      PRIMARY KEY (message_id, kind, position)
    ) STRICT''',
    'CREATE INDEX message_addresses_by_address ON message_addresses (address COLLATE NOCASE)',

    // Selected headers needed by sorting, unsubscribe and phishing checks.
    '''
    CREATE TABLE message_headers (
      message_id INTEGER NOT NULL REFERENCES messages (id) ON DELETE CASCADE,
      name TEXT NOT NULL CHECK (name = lower(name)),
      position INTEGER NOT NULL,
      value TEXT NOT NULL,
      PRIMARY KEY (message_id, name, position)
    ) STRICT''',

    // Full raw messages that have been downloaded (opened or prefetched;
    // since version 21 also the text alone, see there).
    '''
    CREATE TABLE message_bodies (
      message_id INTEGER PRIMARY KEY REFERENCES messages (id) ON DELETE CASCADE,
      raw BLOB NOT NULL,
      fetched_at INTEGER NOT NULL
    ) STRICT''',

    // Full-text search; rowid = messages.id. Trigram matching works for
    // every script, including Chinese and Japanese without word spaces.
    "CREATE VIRTUAL TABLE message_search USING fts5 (subject, participants, body, tokenize = 'trigram remove_diacritics 1')",
    '''
    CREATE TRIGGER messages_search_cleanup AFTER DELETE ON messages BEGIN
      DELETE FROM message_search WHERE rowid = old.id;
    END''',

    // Actions done offline (or not yet confirmed by the server), replayed
    // in order on reconnect. Every action is safe to repeat.
    '''
    CREATE TABLE outbox (
      id INTEGER PRIMARY KEY,
      account_id INTEGER NOT NULL REFERENCES accounts (id) ON DELETE CASCADE,
      action TEXT NOT NULL,
      data BLOB,
      state TEXT NOT NULL DEFAULT 'pending' CHECK (state IN ('pending', 'failed')),
      attempts INTEGER NOT NULL DEFAULT 0,
      last_error TEXT,
      created_at INTEGER NOT NULL,
      not_before INTEGER NOT NULL DEFAULT 0
    ) STRICT''',
    'CREATE INDEX outbox_by_account ON outbox (account_id, state, id)',
  ]),

  // Sorting (Stage 7). A message's shown category is now derived: the
  // user's choice for its mailing list or sender if there is one, else the
  // automatic decision. Keeping both lets a choice be undone without
  // downloading anything again.
  Migration(2, [
    // The automatic decision (rules now, provider labels later).
    '''
    ALTER TABLE messages ADD COLUMN auto_category TEXT NOT NULL DEFAULT 'people'
      CHECK (auto_category IN ('people', 'newsletters', 'notifications'))''',
    '''
    ALTER TABLE messages ADD COLUMN auto_source TEXT NOT NULL DEFAULT 'rule'
      CHECK (auto_source IN ('rule', 'provider'))''',
    // Normalized List-Id (lower case), so a choice can follow a list.
    'ALTER TABLE messages ADD COLUMN list_id TEXT',
    // Version 1 only had automatic decisions in practice (no UI could set
    // a manual one), so every stored category is carried over as one.
    '''
    UPDATE messages SET auto_category = category,
      auto_source = CASE WHEN category_source = 'provider' THEN 'provider' ELSE 'rule' END''',
    'UPDATE messages SET category_source = auto_source',
    'CREATE INDEX messages_by_from_address ON messages (from_address COLLATE NOCASE)',
    'CREATE INDEX messages_by_list_id ON messages (list_id) WHERE list_id IS NOT NULL',

    // "Move to People / Newsletters / Notifications": remembered per
    // mailing list or per sender. Local-only until multi-device app data
    // sync (M3). Keys are stored in lower case.
    '''
    CREATE TABLE category_choices (
      scope TEXT NOT NULL CHECK (scope IN ('sender', 'list')),
      key TEXT NOT NULL COLLATE NOCASE CHECK (length(key) BETWEEN 1 AND 512),
      category TEXT NOT NULL CHECK (category IN ('people', 'newsletters', 'notifications')),
      updated_at INTEGER NOT NULL,
      PRIMARY KEY (scope, key)
    ) STRICT''',

    // Small app-wide values (e.g. which sorting rules version the stored
    // categories were computed with).
    '''
    CREATE TABLE settings (
      key TEXT PRIMARY KEY,
      value TEXT NOT NULL
    ) STRICT''',
  ]),

  // Sorting is fully automatic (decided after Stage 7): "Move to" choices
  // are gone, so the shown category is the automatic one again. Custom
  // folders replace manual sorting.
  Migration(3, [
    'UPDATE messages SET category = auto_category, category_source = auto_source',
    'DROP TABLE category_choices',
    'DROP INDEX messages_by_list_id',
    'ALTER TABLE messages DROP COLUMN auto_category',
    'ALTER TABLE messages DROP COLUMN auto_source',
  ]),

  // Writing mail (Stage 9): drafts being written, saved here every few
  // seconds so nothing is lost if the app stops. Closing the window moves
  // a draft to the server's Drafts folder.
  Migration(4, [
    '''
    CREATE TABLE drafts (
      id INTEGER PRIMARY KEY,
      account_id INTEGER NOT NULL REFERENCES accounts (id) ON DELETE CASCADE,
      content TEXT NOT NULL,
      saved_message_id TEXT,
      updated_at INTEGER NOT NULL
    ) STRICT''',
    '''
    CREATE TABLE draft_attachments (
      draft_id INTEGER NOT NULL REFERENCES drafts (id) ON DELETE CASCADE,
      position INTEGER NOT NULL,
      file_name TEXT NOT NULL,
      mime_type TEXT NOT NULL,
      data BLOB NOT NULL,
      PRIMARY KEY (draft_id, position)
    ) STRICT''',
  ]),

  // Custom folders (Stage 10): the user's rules that move new inbox mail
  // into a folder on the server. A rule goes when its folder goes (deleted
  // or renamed elsewhere), so mail never lands somewhere unexpected.
  Migration(5, [
    '''
    CREATE TABLE folder_rules (
      id INTEGER PRIMARY KEY,
      account_id INTEGER NOT NULL REFERENCES accounts (id) ON DELETE CASCADE,
      mailbox_id INTEGER NOT NULL REFERENCES mailboxes (id) ON DELETE CASCADE,
      field TEXT NOT NULL CHECK (field IN ('fromAddress', 'fromDomain', 'toAddress', 'subject')),
      value TEXT NOT NULL CHECK (length(value) BETWEEN 1 AND 320),
      applies_from INTEGER NOT NULL,
      created_at INTEGER NOT NULL
    ) STRICT''',
    'CREATE INDEX folder_rules_by_account ON folder_rules (account_id, id)',
    // Messages a rule already moved (by Message-ID): never moved twice, so
    // one the user brings back to the inbox stays there.
    '''
    CREATE TABLE rule_moves (
      account_id INTEGER NOT NULL REFERENCES accounts (id) ON DELETE CASCADE,
      message_id_header TEXT NOT NULL,
      moved_at INTEGER NOT NULL,
      PRIMARY KEY (account_id, message_id_header)
    ) STRICT''',
  ]),

  // Speed (UI revamp): the Smart Inbox section is stored per message and
  // indexed, so lists and counts no longer work it out for the whole
  // inbox on every refresh. See SectionSql for how it stays current.
  Migration(6, [
    '''
    ALTER TABLE messages ADD COLUMN section TEXT NOT NULL DEFAULT 'general'
      CHECK (section IN ('pinned', 'important', 'general', 'notifications', 'newsletters'))''',
    'UPDATE messages SET section = ${SectionSql.migration6Expression}',
    'CREATE INDEX messages_by_section ON messages (mailbox_id, section, received_at DESC, id DESC)',
    // Unread counts per folder read only unread rows.
    'CREATE INDEX messages_unread ON messages (mailbox_id, section) WHERE (flags & 1) = 0',
    // Pins across every folder, newest first.
    'CREATE INDEX messages_pinned ON messages (received_at DESC, id DESC) WHERE (flags & 4) != 0',
    // Replies to the user's own mail (Important).
    'CREATE INDEX messages_by_in_reply_to ON messages (in_reply_to) WHERE in_reply_to IS NOT NULL',
  ]),

  // Unsubscribe (Stage 13): lists the user left, to show on later mail.
  Migration(7, [
    '''
    CREATE TABLE unsubscriptions (
      id INTEGER PRIMARY KEY,
      account_id INTEGER NOT NULL REFERENCES accounts (id) ON DELETE CASCADE,
      list_key TEXT NOT NULL CHECK (length(list_key) BETWEEN 1 AND 400),
      list_name TEXT NOT NULL,
      kind TEXT NOT NULL CHECK (kind IN ('oneClick', 'email', 'webPage')),
      at INTEGER NOT NULL,
      UNIQUE (account_id, list_key)
    ) STRICT''',
  ]),

  // Block sender (Stage 14): for every account. Mail from a blocked
  // sender goes to Junk on the server; see SenderBlocker in mail_sync.
  Migration(8, [
    '''
    CREATE TABLE blocked_senders (
      id INTEGER PRIMARY KEY,
      kind TEXT NOT NULL CHECK (kind IN ('address', 'domain')),
      value TEXT NOT NULL CHECK (length(value) BETWEEN 3 AND 320 AND value = lower(value)),
      since INTEGER NOT NULL,
      UNIQUE (kind, value)
    ) STRICT''',
  ]),

  // Load images (Stage 15): senders whose images load without asking.
  Migration(9, [
    '''
    CREATE TABLE image_senders (
      id INTEGER PRIMARY KEY,
      address TEXT NOT NULL UNIQUE CHECK (length(address) BETWEEN 3 AND 320 AND address = lower(address)),
      since INTEGER NOT NULL
    ) STRICT''',
  ]),

  // App data sync (Stage 18): removals other devices must learn about,
  // and the last merged state of all devices (so data from a device that
  // stopped syncing isn't lost).
  Migration(10, [
    '''
    CREATE TABLE sync_tombstones (
      key TEXT PRIMARY KEY,
      kind TEXT NOT NULL,
      deleted_at INTEGER NOT NULL,
      device TEXT NOT NULL
    ) STRICT''',
    '''
    CREATE TABLE sync_state (
      key TEXT PRIMARY KEY,
      record TEXT NOT NULL
    ) STRICT''',
  ]),

  // Read receipts (Stage 20): messages that asked for one, the receipts
  // that came back, and incoming reports already read.
  Migration(11, [
    '''
    CREATE TABLE receipt_requests (
      account_id INTEGER NOT NULL REFERENCES accounts (id) ON DELETE CASCADE,
      message_id_header TEXT NOT NULL,
      requested_at INTEGER NOT NULL,
      PRIMARY KEY (account_id, message_id_header)
    ) STRICT''',
    '''
    CREATE TABLE read_receipts (
      account_id INTEGER NOT NULL REFERENCES accounts (id) ON DELETE CASCADE,
      message_id_header TEXT NOT NULL,
      recipient TEXT NOT NULL,
      disposition TEXT NOT NULL CHECK (disposition IN ('displayed', 'deleted', 'dispatched', 'processed')),
      at INTEGER NOT NULL,
      PRIMARY KEY (account_id, message_id_header, recipient)
    ) STRICT''',
    '''
    CREATE TABLE processed_reports (
      message_id INTEGER PRIMARY KEY REFERENCES messages (id) ON DELETE CASCADE
    ) STRICT''',
  ]),

  // OAuth sign-in (Stage 22): how an account logs in. Its keychain entry
  // holds a password or, for OAuth, its tokens.
  Migration(12, [
    '''
    ALTER TABLE accounts ADD COLUMN sign_in TEXT NOT NULL DEFAULT 'password'
      CHECK (sign_in = 'password' OR sign_in LIKE 'oauth:%')''',
  ]),

  // Codes (verification codes, sign-in and password reset links): a
  // category and Smart Inbox section of their own, and the code found in
  // the message ('' when it was looked for and none was found). SQLite
  // cannot change a CHECK constraint, so category and section are
  // re-created with the new value allowed.
  Migration(13, [
    'DROP INDEX messages_by_category_date',
    'ALTER TABLE messages RENAME COLUMN category TO category_v12',
    '''
    ALTER TABLE messages ADD COLUMN category TEXT NOT NULL DEFAULT 'people'
      CHECK (category IN ('people', 'newsletters', 'notifications', 'codes'))''',
    'UPDATE messages SET category = category_v12',
    'ALTER TABLE messages DROP COLUMN category_v12',
    'CREATE INDEX messages_by_category_date ON messages (category, received_at DESC, id DESC)',
    'DROP INDEX messages_by_section',
    'DROP INDEX messages_unread',
    'ALTER TABLE messages RENAME COLUMN section TO section_v12',
    '''
    ALTER TABLE messages ADD COLUMN section TEXT NOT NULL DEFAULT 'general'
      CHECK (section IN ('pinned', 'codes', 'important', 'general', 'notifications', 'newsletters'))''',
    'UPDATE messages SET section = section_v12',
    'ALTER TABLE messages DROP COLUMN section_v12',
    'CREATE INDEX messages_by_section ON messages (mailbox_id, section, received_at DESC, id DESC)',
    'CREATE INDEX messages_unread ON messages (mailbox_id, section) WHERE (flags & 1) = 0',
    '''
    ALTER TABLE messages ADD COLUMN code TEXT
      CHECK (code IS NULL OR length(code) <= 16)''',
  ]),

  // The Screener: mail from first-time senders waits in a section of its
  // own until the user lets the sender in or screens them out. Decisions
  // are per address or per domain, for every account (like blocks). The
  // section is re-created with the new value allowed, as in version 13.
  Migration(14, [
    'DROP INDEX messages_by_section',
    'DROP INDEX messages_unread',
    'ALTER TABLE messages RENAME COLUMN section TO section_v13',
    '''
    ALTER TABLE messages ADD COLUMN section TEXT NOT NULL DEFAULT 'general'
      CHECK (section IN ('pinned', 'codes', 'screener', 'important', 'general', 'notifications', 'newsletters'))''',
    'UPDATE messages SET section = section_v13',
    'ALTER TABLE messages DROP COLUMN section_v13',
    'CREATE INDEX messages_by_section ON messages (mailbox_id, section, received_at DESC, id DESC)',
    'CREATE INDEX messages_unread ON messages (mailbox_id, section) WHERE (flags & 1) = 0',
    '''
    CREATE TABLE screener_senders (
      id INTEGER PRIMARY KEY,
      kind TEXT NOT NULL CHECK (kind IN ('address', 'domain')),
      value TEXT NOT NULL CHECK (length(value) BETWEEN 3 AND 320 AND value = lower(value)),
      decision TEXT NOT NULL CHECK (decision IN ('in', 'out')),
      since INTEGER NOT NULL,
      UNIQUE (kind, value)
    ) STRICT''',
  ]),

  // Snooze: mail put away until a chosen time, by Message-ID (the same on
  // every device). While snoozed it is in a section of its own, hidden
  // from the inbox. Lists are sorted by listed_at, which is received_at
  // except for mail back from snooze (then the time it came back). The
  // section is re-created with the new value allowed, as in version 13.
  Migration(15, [
    'DROP INDEX messages_by_section',
    'DROP INDEX messages_unread',
    'DROP INDEX messages_pinned',
    'ALTER TABLE messages RENAME COLUMN section TO section_v14',
    '''
    ALTER TABLE messages ADD COLUMN section TEXT NOT NULL DEFAULT 'general'
      CHECK (section IN ('pinned', 'codes', 'screener', 'snoozed', 'important', 'general', 'notifications', 'newsletters'))''',
    'UPDATE messages SET section = section_v14',
    'ALTER TABLE messages DROP COLUMN section_v14',
    'ALTER TABLE messages ADD COLUMN listed_at INTEGER NOT NULL DEFAULT 0',
    'UPDATE messages SET listed_at = received_at',
    'CREATE INDEX messages_by_section ON messages (mailbox_id, section, listed_at DESC, id DESC)',
    'CREATE INDEX messages_unread ON messages (mailbox_id, section) WHERE (flags & 1) = 0',
    'CREATE INDEX messages_pinned ON messages (listed_at DESC, id DESC) WHERE (flags & 4) != 0',
    'CREATE INDEX messages_by_mailbox_listed ON messages (mailbox_id, listed_at DESC, id DESC)',
    '''
    CREATE TABLE snoozes (
      message_id TEXT PRIMARY KEY CHECK (length(message_id) BETWEEN 1 AND 998),
      until INTEGER NOT NULL,
      changed_at INTEGER NOT NULL
    ) STRICT''',
  ]),

  // Speed (Screener): the sender's domain is stored, so a domain decision
  // or block is found by probing its index instead of comparing every
  // decision against every message; and a message's References are
  // stored one per row, so "is this a reply to something the user sent"
  // is an index lookup instead of a search through every sent message.
  // See SectionSql. Both are filled from the columns they come from.
  Migration(16, [
    'ALTER TABLE messages ADD COLUMN from_domain TEXT',
    '''
    UPDATE messages SET from_domain = lower(substr(from_address,
      length(rtrim(from_address, replace(from_address, '@', ''))) + 1))
      WHERE from_address IS NOT NULL AND instr(from_address, '@') > 0''',
    'CREATE INDEX messages_by_from_domain ON messages (from_domain) WHERE from_domain IS NOT NULL',
    '''
    CREATE TABLE message_references (
      message_id INTEGER NOT NULL REFERENCES messages (id) ON DELETE CASCADE,
      ref TEXT NOT NULL,
      PRIMARY KEY (message_id, ref)
    ) STRICT''',
    'CREATE INDEX message_references_by_ref ON message_references (ref)',
    '''
    WITH RECURSIVE split (message_id, ref, rest) AS (
      SELECT id, '', thread_references || ' ' FROM messages
        WHERE coalesce(thread_references, '') != ''
      UNION ALL
      SELECT message_id, substr(rest, 1, instr(rest, ' ') - 1), substr(rest, instr(rest, ' ') + 1)
        FROM split WHERE rest != ''
    )
    INSERT OR IGNORE INTO message_references (message_id, ref)
      SELECT message_id, ref FROM split WHERE length(ref) > 0''',
  ]),

  // Forgiving search: the words of subjects and sender names, with how
  // many messages have each, so a typo can be corrected to a word that is
  // in the user's mail. An index of each word's trigrams finds the words
  // close to a typed one. The SQL function `search_words_of` (added by
  // MailDatabase) gives a message's words.
  //
  // New mail is listed in `search_words_new` and counted with the rest of
  // its batch (SearchWordsRepository.addNew), which is cheaper than one
  // message at a time. Mail stored before this version is counted in the
  // background, in batches: messages with an id up to
  // `search_words_pending.below` are not counted yet.
  Migration(17, [
    '''
    CREATE TABLE search_words (
      id INTEGER PRIMARY KEY,
      word TEXT NOT NULL UNIQUE,
      count INTEGER NOT NULL
    ) STRICT''',
    // rowid = search_words.id; the word as `^^word$$`, so its first and
    // last letters make trigrams of their own.
    "CREATE VIRTUAL TABLE search_word_trigrams USING fts5 (word, tokenize = 'trigram', content = '', contentless_delete = 1, detail = 'none')",
    '''
    CREATE TABLE search_words_new (
      message_id INTEGER PRIMARY KEY
    ) STRICT''',
    '''
    CREATE TABLE search_words_pending (
      id INTEGER PRIMARY KEY CHECK (id = 1),
      below INTEGER NOT NULL
    ) STRICT''',
    'INSERT INTO search_words_pending (id, below) SELECT 1, coalesce(max(id), 0) FROM messages',
    r"""
    CREATE TRIGGER search_words_added AFTER INSERT ON search_words BEGIN
      INSERT INTO search_word_trigrams (rowid, word) VALUES (new.id, '^^' || new.word || '$$');
    END""",
    // A word no message has any more is forgotten.
    '''
    CREATE TRIGGER search_words_unused AFTER UPDATE OF count ON search_words
    WHEN new.count <= 0 BEGIN
      DELETE FROM search_word_trigrams WHERE rowid = old.id;
      DELETE FROM search_words WHERE id = old.id;
    END''',
    '''
    CREATE TRIGGER messages_words_insert AFTER INSERT ON messages
    WHEN new.id > (SELECT below FROM search_words_pending) BEGIN
      INSERT OR IGNORE INTO search_words_new (message_id) VALUES (new.id);
    END''',
    '''
    CREATE TRIGGER messages_words_delete AFTER DELETE ON messages
    WHEN old.id > (SELECT below FROM search_words_pending) BEGIN
      UPDATE search_words SET count = count - 1
        WHERE NOT EXISTS (SELECT 1 FROM search_words_new WHERE message_id = old.id)
        AND word IN (SELECT value FROM json_each(search_words_of(old.subject, old.from_name, old.from_address)));
      DELETE FROM search_words_new WHERE message_id = old.id;
    END''',
    '''
    CREATE TRIGGER messages_words_update AFTER UPDATE OF subject, from_name, from_address ON messages
    WHEN old.id > (SELECT below FROM search_words_pending)
      AND (old.subject IS NOT new.subject OR old.from_name IS NOT new.from_name
        OR old.from_address IS NOT new.from_address)
      AND NOT EXISTS (SELECT 1 FROM search_words_new WHERE message_id = old.id) BEGIN
      UPDATE search_words SET count = count - 1 WHERE word IN
        (SELECT value FROM json_each(search_words_of(old.subject, old.from_name, old.from_address)))
        AND word NOT IN
        (SELECT value FROM json_each(search_words_of(new.subject, new.from_name, new.from_address)));
      INSERT INTO search_words (word, count)
        SELECT value, 1 FROM json_each(search_words_of(new.subject, new.from_name, new.from_address))
        WHERE value NOT IN
          (SELECT value FROM json_each(search_words_of(old.subject, old.from_name, old.from_address)))
        ON CONFLICT (word) DO UPDATE SET count = count + 1;
    END''',
  ]),

  // Speed: "has the user written to this sender" (the Important section,
  // the Screener) looks up the sender's address among the To, Cc and Bcc
  // of sent mail. By address alone, the index also holds the From row of
  // every message from that sender, all read and skipped for each
  // message: with thousands of emails from one sender, marking them read
  // or putting them back took seconds per hundred. With the kind in the
  // index, the From rows are skipped by the index itself.
  Migration(18, [
    'CREATE INDEX message_addresses_by_address_kind ON message_addresses (address COLLATE NOCASE, kind)',
    'DROP INDEX message_addresses_by_address',
  ]),

  // Speed: the Smart Inbox's counts leave read receipts out, which read
  // every inbox row and its Content-Type (about 15 ms for 18,000 inbox
  // emails, after every sync). With the receipts' headers in an index of
  // their own (a handful of rows), the counts read only indexes. Stores
  // nothing new.
  Migration(19, [
    'CREATE INDEX message_headers_reports ON message_headers (message_id) WHERE ${SectionSql.reportHeader}',
  ]),

  // What each email is about, as a vector of the on-device embedding
  // (package:mail_embed): 256 signed bytes made from the sender's name,
  // the subject and the start of the text (the preview until the body is
  // downloaded), with the model's tag, so a new model makes them again.
  // Made on the device, kept only here, deleted with the email.
  //
  // learned_vectors: the vectors of the emails the user corrected ("Not
  // a booking": label -1; "List again": +1), per kind, so emails like
  // them are judged by how alike they are. Kept with what was learned
  // (until "Forget what it learned"), also after the email is gone; the
  // vector is filled in from message_vectors when the email had none
  // yet. A row of label 0 marks a kind corrected before there were
  // vectors. Never synced to other devices.
  Migration(20, [
    '''
    CREATE TABLE message_vectors (
      message_id INTEGER PRIMARY KEY REFERENCES messages (id) ON DELETE CASCADE,
      model TEXT NOT NULL,
      from_body INTEGER NOT NULL CHECK (from_body IN (0, 1)),
      vector BLOB NOT NULL
    ) STRICT''',
    '''
    CREATE TABLE learned_vectors (
      id INTEGER PRIMARY KEY,
      kind TEXT NOT NULL,
      label INTEGER NOT NULL CHECK (label IN (-1, 0, 1)),
      domain TEXT,
      message_id INTEGER,
      model TEXT,
      vector BLOB
    ) STRICT''',
    'CREATE INDEX learned_vectors_by_kind ON learned_vectors (kind, label)',
  ]),

  // "Available offline": the text of recent mail is downloaded ahead of
  // time, its text/plain and text/html parts only, never its attachments
  // (text_only = 1; the body is a message of the original header and
  // those parts). Opening it online downloads the whole message as
  // before, which replaces it (text_only = 0). opened_at: when the user
  // last opened it, so "Free up space" keeps what was read lately. Kept
  // only in this encrypted store, like every body.
  Migration(21, [
    'ALTER TABLE message_bodies ADD COLUMN text_only INTEGER NOT NULL DEFAULT 0 CHECK (text_only IN (0, 1))',
    'ALTER TABLE message_bodies ADD COLUMN opened_at INTEGER',
    'CREATE INDEX message_bodies_text_only ON message_bodies (message_id) WHERE text_only = 1',
  ]),

  // Speed: "Block everyone at" a domain found the inbox's mail from it
  // and its subdomains by a suffix match on every inbox sender, which no
  // index can serve. The sender's domain is also stored reversed with a
  // dot in front (`shop.example` as `elpmaxe.pohs.`), so a domain and
  // its subdomains are one range of an index. Filled from from_domain.
  Migration(22, [
    'ALTER TABLE messages ADD COLUMN from_domain_reversed TEXT',
    '''
    CREATE TEMP TABLE reversed_domains (
      domain TEXT PRIMARY KEY,
      reversed TEXT NOT NULL
    )''',
    '''
    WITH RECURSIVE step (domain, rest, reversed) AS (
      SELECT DISTINCT from_domain, '.' || from_domain, '' FROM messages
        WHERE from_domain IS NOT NULL
      UNION ALL
      SELECT domain, substr(rest, 2), substr(rest, 1, 1) || reversed
        FROM step WHERE rest != ''
    )
    INSERT INTO temp.reversed_domains (domain, reversed)
      SELECT domain, reversed FROM step WHERE rest = ''
    ''',
    '''
    UPDATE messages SET from_domain_reversed = (
      SELECT r.reversed FROM temp.reversed_domains r
        WHERE r.domain = messages.from_domain)
      WHERE from_domain IS NOT NULL''',
    'DROP TABLE temp.reversed_domains',
    'CREATE INDEX messages_by_mailbox_domain ON messages (mailbox_id, from_domain_reversed) WHERE from_domain_reversed IS NOT NULL',
  ]),

  // Speed: a search by filters alone (unread, has attachment, a date
  // range) lists all mail newest first; without an index on the date
  // alone, every message was sorted first.
  Migration(23, [
    'CREATE INDEX messages_by_date ON messages (received_at DESC, id DESC)',
  ]),

  // An account that came from another device by sync, without its
  // password: it waits for the user to sign in on this device and
  // doesn't sync until then.
  Migration(24, [
    'ALTER TABLE accounts ADD COLUMN needs_sign_in INTEGER NOT NULL DEFAULT 0 CHECK (needs_sign_in IN (0, 1))',
  ]),
];
