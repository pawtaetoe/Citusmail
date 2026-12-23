// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:convert';

import 'package:mail_protocol/mail_protocol.dart';

import '../database/mail_database.dart';
import 'setting.dart';
import 'settings_repository.dart';

/// Settings about one account, folder or message, by its id. They have no
/// foreign key, so [dropOrphans] removes them with what they are about.
///
/// Add every new one here: an account must leave nothing behind.
final class OwnedSettings {
  OwnedSettings(this._db) : _settings = SettingsRepository(_db);

  final MailDatabase _db;
  final SettingsRepository _settings;

  /// Names stored once per account, as [ofAccount] writes them.
  static const accountNames = {
    'notify.mark',
    'notify.shown',
    'receipts.matcher',
    'receipts.reports',
    'serverRules',
    'sync.archived',
    'sync.archivedFill',
  };

  /// Names stored once per folder, as [ofMailbox] writes them.
  static const mailboxNames = {
    'scan.blocks',
    'scan.rules',
    'scan.screener',
    'sync.folder',
  };

  /// The key of [name] for one account.
  static String ofAccount(String name, AccountId id) {
    assert(accountNames.contains(name), '$name is not in accountNames');
    return '$name.${id.value}';
  }

  /// The key of [name] for one folder.
  static String ofMailbox(String name, MailboxId id) {
    assert(mailboxNames.contains(name), '$name is not in mailboxNames');
    return '$name.${id.value}';
  }

  /// Removes what is kept about accounts, folders and messages that are
  /// gone. Values it can't read are left as they are.
  void dropOrphans() => _db.transaction(() {
    final accounts = _ids('accounts');
    _dropKeys(accountNames, accounts);
    _dropKeys(mailboxNames, _ids('mailboxes'));

    const syncAccount = IntSetting('sync.account');
    final chosen = syncAccount.readOrNull(_settings);
    if (chosen != null && !accounts.contains(chosen)) {
      syncAccount.clear(_settings);
    }

    _filterTexts(
      'ui.openAccounts',
      (id) => accounts.contains(int.tryParse(id)),
    );
    const goTo = 'go.account.';
    _filterTexts(
      'commandBar.recent',
      (id) =>
          !id.startsWith(goTo) ||
          accounts.contains(int.tryParse(id.substring(goTo.length))),
    );
    _filterJson('followUps.list', 'account', accounts.contains);
    _filterJson('unsubscribe.queued', 'account', accounts.contains);

    // Message ids are used again too.
    for (final key in const ['autoRead.failed', 'offline.unreadable']) {
      _filterTexts(key, (entry) {
        final id = int.tryParse(entry.split(':').first);
        return id != null && _hasMessage(id);
      });
    }
    _filterJson('ai.sorting.log', 'id', _hasMessage);
  });

  Set<int> _ids(String table) => {
    for (final row in _db.select('SELECT id FROM $table'))
      row.columnAt(0) as int,
  };

  bool _hasMessage(int id) =>
      _db.select('SELECT 1 FROM messages WHERE id = ?', [id]).isNotEmpty;

  void _dropKeys(Set<String> names, Set<int> existing) {
    for (final row in _db.select('SELECT key FROM settings')) {
      final key = row.columnAt(0) as String;
      final dot = key.lastIndexOf('.');
      if (dot < 0 || !names.contains(key.substring(0, dot))) continue;
      final id = int.tryParse(key.substring(dot + 1));
      if (id != null && !existing.contains(id)) _settings.delete(key);
    }
  }

  void _filterTexts(String key, bool Function(String item) keep) {
    final setting = StringListSetting(key);
    final items = setting.read(_settings);
    final kept = items.where(keep).toList();
    if (kept.length != items.length) setting.write(_settings, kept);
  }

  /// Keeps the items of a JSON array whose [field] is an id that [keep]
  /// accepts; an item is an object, or one written as JSON text.
  void _filterJson(String key, String field, bool Function(int id) keep) {
    final stored = _settings.read(key);
    final items = stored == null ? null : _decode(stored);
    if (items is! List<Object?>) return;
    bool kept(Object? item) {
      final json = item is String ? _decode(item) : item;
      final id = json is Map ? json[field] : null;
      return id is! int || keep(id);
    }

    final left = items.where(kept).toList();
    if (left.length != items.length) _settings.write(key, jsonEncode(left));
  }

  static Object? _decode(String text) {
    try {
      return jsonDecode(text);
    } on FormatException {
      return null;
    }
  }
}
