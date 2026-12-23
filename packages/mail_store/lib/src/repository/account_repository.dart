// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:math';

import 'package:mail_protocol/mail_protocol.dart';
import 'package:sqlite3/sqlite3.dart';

import '../database/mail_database.dart';
import '../database/store_exception.dart';
import '../model/account.dart';
import 'app_data_sync_repository.dart';
import 'owned_settings.dart';
import 'setting.dart';
import 'settings_repository.dart';

/// Accounts. Removing an account removes all of its folders, messages and
/// queued actions (foreign keys cascade, and secure_delete overwrites them).
final class AccountRepository {
  AccountRepository(this._db);

  final MailDatabase _db;

  static const _columns =
      'id, email, display_name, username, imap_host, imap_port, imap_security, '
      'smtp_host, smtp_port, smtp_security, sort_order, created_at, sign_in, needs_sign_in';

  /// The id the next account gets. SQLite would give the highest one
  /// again once its account is removed.
  static const _nextId = IntSetting('accounts.nextId', fallback: 1);

  /// Takes the next id, for good.
  int _takeId() {
    final id = _freeId();
    _nextId.write(SettingsRepository(_db), id + 1);
    return id;
  }

  /// An id no account ever had (as far as known: older versions did not
  /// note them).
  int _freeId() {
    final highest =
        _db
                .select('SELECT coalesce(max(id), 0) FROM accounts')
                .first
                .columnAt(0)
            as int;
    return max(_nextId.read(SettingsRepository(_db)), highest + 1);
  }

  Account add(NewAccount account) => _insert(account);

  /// Adds [account] as it came from another device by sync: it needs
  /// sign-in here ([Account.needsSignIn]) and keeps the time it was added
  /// there.
  Account addFromSync(NewAccount account, {required DateTime createdAt}) =>
      _insert(account, createdAt: createdAt, needsSignIn: true);

  /// The user signed in to an account that came by sync.
  void markSignedIn(AccountId id) => _db.execute(
    'UPDATE accounts SET needs_sign_in = 0 WHERE id = ?',
    [id.value],
  );

  Account _insert(
    NewAccount account, {
    DateTime? createdAt,
    bool needsSignIn = false,
  }) => _db.transaction(() {
    final next =
        _db
                .select(
                  'SELECT coalesce(max(sort_order), -1) + 1 FROM accounts',
                )
                .first
                .columnAt(0)
            as int;
    // An older version may have left settings for the id.
    OwnedSettings(_db).dropOrphans();
    final id = _takeId();
    try {
      _db.execute(
        'INSERT INTO accounts (id, email, display_name, username, imap_host, imap_port, imap_security, '
        'smtp_host, smtp_port, smtp_security, sort_order, created_at, sign_in, needs_sign_in) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
        [
          id,
          account.email,
          account.displayName,
          account.username,
          account.imap.host,
          account.imap.port,
          account.imap.security.name,
          account.smtp.host,
          account.smtp.port,
          account.smtp.security.name,
          next,
          (createdAt ?? DateTime.now()).toUtc().millisecondsSinceEpoch,
          switch (account.oauthProvider) {
            final provider? => 'oauth:$provider',
            null => 'password',
          },
          needsSignIn ? 1 : 0,
        ],
      );
    } on SqliteException catch (e) {
      if (e.extendedResultCode == 2067) {
        throw DuplicateAccountException(account.email); // UNIQUE
      }
      rethrow;
    }
    return byId(AccountId(id))!;
  });

  List<Account> all() => _db
      .select('SELECT $_columns FROM accounts ORDER BY sort_order, id')
      .map(_fromRow)
      .toList(growable: false);

  Account? byId(AccountId id) {
    final rows = _db.select('SELECT $_columns FROM accounts WHERE id = ?', [
      id.value,
    ]);
    return rows.isEmpty ? null : _fromRow(rows.first);
  }

  /// Changes name, login or servers (the email address is the identity).
  void update(Account account) {
    _db.execute(
      'UPDATE accounts SET display_name = ?, username = ?, imap_host = ?, imap_port = ?, imap_security = ?, '
      'smtp_host = ?, smtp_port = ?, smtp_security = ?, sort_order = ? WHERE id = ?',
      [
        account.displayName,
        account.username,
        account.imap.host,
        account.imap.port,
        account.imap.security.name,
        account.smtp.host,
        account.smtp.port,
        account.smtp.security.name,
        account.sortOrder,
        account.id.value,
      ],
    );
  }

  /// Changes how the account signs in: with [oauthProvider] (`google`),
  /// or with a password when null. The caller writes the matching secret
  /// to the keychain.
  void setSignIn(AccountId id, {String? oauthProvider}) =>
      _db.execute('UPDATE accounts SET sign_in = ? WHERE id = ?', [
        switch (oauthProvider) {
          final provider? => 'oauth:$provider',
          null => 'password',
        },
        id.value,
      ]);

  /// Puts the accounts in the order of [ids] (any others keep their order,
  /// after them). The first is the "top" account: new messages are sent
  /// from it unless another is chosen.
  void reorder(List<AccountId> ids) => _db.transaction(() {
    final current = [for (final a in all()) a.id];
    final ordered = [
      for (final id in ids)
        if (current.contains(id)) id,
      for (final id in current)
        if (!ids.contains(id)) id,
    ];
    for (final (i, id) in ordered.indexed) {
      _db.execute('UPDATE accounts SET sort_order = ? WHERE id = ?', [
        i,
        id.value,
      ]);
    }
  });

  /// Removes the account and everything stored for it, its settings too.
  /// The caller also removes its keychain entry.
  void remove(AccountId id) => _db.transaction(() {
    _nextId.write(SettingsRepository(_db), _freeId());
    _db.execute('DELETE FROM accounts WHERE id = ?', [id.value]);
    OwnedSettings(_db).dropOrphans();
  });

  /// The user removed [account]: as [remove], and remembered for the
  /// user's other devices (at [at] by [device]: when that removal came
  /// from one of them).
  void removeAndRecord(Account account, {DateTime? at, String? device}) =>
      _db.transaction(() {
        remove(account.id);
        AppDataSyncRepository(_db).recordRemoval(
          AppDataKeys.account(account.email),
          'account',
          at: at,
          device: device,
        );
      });

  static Account _fromRow(Row row) => Account(
    id: AccountId(row['id'] as int),
    email: row['email'] as String,
    displayName: row['display_name'] as String?,
    username: row['username'] as String,
    imap: ServerSettings(
      host: row['imap_host'] as String,
      port: row['imap_port'] as int,
      security: ConnectionSecurity.values.byName(
        row['imap_security'] as String,
      ),
    ),
    smtp: ServerSettings(
      host: row['smtp_host'] as String,
      port: row['smtp_port'] as int,
      security: ConnectionSecurity.values.byName(
        row['smtp_security'] as String,
      ),
    ),
    sortOrder: row['sort_order'] as int,
    createdAt: DateTime.fromMillisecondsSinceEpoch(
      row['created_at'] as int,
      isUtc: true,
    ),
    oauthProvider: switch (row['sign_in'] as String) {
      final s when s.startsWith('oauth:') => s.substring('oauth:'.length),
      _ => null,
    },
    needsSignIn: row['needs_sign_in'] == 1,
  );
}
