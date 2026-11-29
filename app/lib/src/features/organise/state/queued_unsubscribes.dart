// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:convert';

import 'package:mail_store/mail_store.dart';

/// A one-click unsubscription asked for while offline.
final class QueuedUnsubscribe {
  const QueuedUnsubscribe({
    required this.url,
    required this.accountId,
    required this.listKey,
    required this.listName,
    required this.at,
  });

  /// The list's own one-click address (List-Unsubscribe-Post), as the
  /// message's checks planned it.
  final Uri url;
  final AccountId accountId;
  final String listKey;
  final String listName;

  /// When the user asked.
  final DateTime at;

  String encode() => jsonEncode({
    'url': url.toString(),
    'account': accountId.value,
    'list': listKey,
    'name': listName,
    'at': at.toUtc().millisecondsSinceEpoch,
  });

  /// Null for anything that isn't one (another version's, or damaged).
  static QueuedUnsubscribe? decode(String text) {
    try {
      final json = jsonDecode(text);
      if (json is! Map<String, Object?>) return null;
      final url = Uri.tryParse(json['url'] as String? ?? '');
      final account = json['account'];
      final list = json['list'];
      final name = json['name'];
      final at = json['at'];
      if (url == null ||
          url.scheme != 'https' ||
          account is! int ||
          list is! String ||
          name is! String ||
          at is! int) {
        return null;
      }
      return QueuedUnsubscribe(
        url: url,
        accountId: AccountId(account),
        listKey: list,
        listName: name,
        at: DateTime.fromMillisecondsSinceEpoch(at, isUtc: true),
      );
    } on Object {
      return null;
    }
  }
}

/// One-click unsubscriptions asked for while offline, sent once the app
/// is back online: the same request to the same address as it would
/// have sent at once, through the same hardened web client, which checks
/// the address again then. Kept on this device in the encrypted store,
/// at most [keep], each for [keepFor].
final class QueuedUnsubscribes {
  QueuedUnsubscribes(this._store);

  final MailStore _store;

  static const setting = JsonListSetting('unsubscribe.queued');

  /// At most this many wait.
  static const keep = 50;

  /// One still unsent after this is dropped (and the user told).
  static const keepFor = Duration(days: 7);

  List<QueuedUnsubscribe> get all => [
    for (final text in setting.read(_store.settings))
      ?QueuedUnsubscribe.decode(text),
  ];

  /// Whether one for [listKey] of [accountId] waits.
  bool waits(AccountId accountId, String listKey) =>
      all.any((q) => q.accountId == accountId && q.listKey == listKey);

  void add(QueuedUnsubscribe item) {
    final kept = [
      for (final q in all)
        if (q.accountId != item.accountId || q.listKey != item.listKey) q,
      item,
    ];
    _write(kept.skip(kept.length > keep ? kept.length - keep : 0));
  }

  void remove(QueuedUnsubscribe item) => _write([
    for (final q in all)
      if (q.accountId != item.accountId || q.listKey != item.listKey) q,
  ]);

  void _write(Iterable<QueuedUnsubscribe> items) =>
      setting.write(_store.settings, [for (final q in items) q.encode()]);
}
