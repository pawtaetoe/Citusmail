// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:mail_store/mail_store.dart';

/// What an account's summary notification shows, if one is up.
enum ShownSummary {
  /// No summary: only notifications of single messages.
  none,

  /// Senders and subjects ("3 new emails"), or "And 2 more".
  list,

  /// Only how many (the app lock was on).
  locked,
}

/// Mail handled since it was announced, to take down (see
/// [ShownNotices.settle]).
final class HandledNotices {
  const HandledNotices({
    required this.handled,
    required this.remaining,
    required this.summary,
  });

  /// Messages read, moved, deleted or snoozed: their notifications go.
  final List<MessageId> handled;

  /// The account's other announced mail, still unread in the inbox,
  /// oldest first.
  final List<StoredMessage> remaining;

  /// The account's summary, as it was posted.
  final ShownSummary summary;
}

/// Which mail has a new-mail notification up, per account, so that it is
/// taken down once the mail is read, archived, deleted or moved: here, by
/// a notification button, or on another device (seen by a sync).
///
/// Kept in the store, not in memory: a background check posts too, and
/// its notifications outlive it. Stays on this device (not a synced
/// preference). Only a few ids per account ([keep]), so a check costs one
/// small read when nothing is up.
final class ShownNotices {
  ShownNotices(this._store);

  final MailStore _store;

  /// Ids kept per account at most; the oldest are let go of.
  static const keep = 60;

  /// `<summary>;<id> <id> …`, oldest first; `<summary>` is the index of
  /// a [ShownSummary].
  static StringSetting _key(AccountId accountId) =>
      StringSetting(OwnedSettings.ofAccount('notify.shown', accountId));

  /// Notes [messages] of [accountId] as announced; [summary] is what the
  /// account's summary shows now ([ShownSummary.none]: left as it was).
  void add(
    AccountId accountId,
    Iterable<MessageId> messages, {
    ShownSummary summary = ShownSummary.none,
  }) => _store.transaction(() {
    final shown = _read(accountId);
    final ids = {...shown.ids, ...messages}.toList();
    _write(
      accountId,
      summary == ShownSummary.none ? shown.summary : summary,
      ids.length > keep ? ids.sublist(ids.length - keep) : ids,
    );
  });

  /// Takes the mail of [accountId] handled since it was announced off the
  /// list, and says what to take down; null when nothing changed.
  HandledNotices? settle(AccountId accountId) => _store.transaction(() {
    final shown = _read(accountId);
    if (shown.ids.isEmpty) return null;
    final unread = _unreadIn(accountId);
    final handled = <MessageId>[];
    final remaining = <StoredMessage>[];
    for (final id in shown.ids) {
      final m = unread(id);
      m == null ? handled.add(id) : remaining.add(m);
    }
    if (handled.isEmpty) return null;
    if (remaining.isEmpty) {
      _key(accountId).clear(_store.settings);
    } else {
      _write(accountId, shown.summary, [for (final m in remaining) m.id]);
    }
    return HandledNotices(
      handled: handled,
      remaining: remaining,
      summary: shown.summary,
    );
  });

  /// Those of [ids] still unread in the inbox of [accountId], as stored now.
  List<StoredMessage> stillUnread(
    AccountId accountId,
    Iterable<MessageId> ids,
  ) => ids.map(_unreadIn(accountId)).nonNulls.toList();

  /// Finds a message, or null once it was read, moved, deleted or snoozed.
  StoredMessage? Function(MessageId id) _unreadIn(AccountId accountId) {
    final inbox = _store.mailboxes.inbox(accountId)?.id;
    return (id) {
      final m = _store.messages.byId(id);
      final handled =
          m == null ||
          m.flags.seen ||
          m.mailboxId != inbox ||
          m.section == SmartSection.snoozed;
      return handled ? null : m;
    };
  }

  /// Lets go of everything noted for [accountId] (the account is being
  /// removed), and says what was up so that it is taken down.
  List<MessageId> forget(AccountId accountId) => _store.transaction(() {
    final shown = _read(accountId);
    _key(accountId).clear(_store.settings);
    return shown.ids;
  });

  ({ShownSummary summary, List<MessageId> ids}) _read(AccountId accountId) {
    final value = _key(accountId).read(_store.settings);
    final parts = value.split(';');
    if (parts.length != 2) return (summary: ShownSummary.none, ids: const []);
    final index = int.tryParse(parts[0]);
    return (
      summary: index != null && index >= 0 && index < ShownSummary.values.length
          ? ShownSummary.values[index]
          : ShownSummary.none,
      ids: [
        for (final part in parts[1].split(' '))
          if (int.tryParse(part) case final id?) MessageId(id),
      ],
    );
  }

  void _write(AccountId accountId, ShownSummary summary, List<MessageId> ids) =>
      _key(accountId).write(
        _store.settings,
        '${summary.index};${[for (final id in ids) id.value].join(' ')}',
      );
}
