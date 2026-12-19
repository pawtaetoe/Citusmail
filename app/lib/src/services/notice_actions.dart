// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_sync/mail_sync.dart';

/// A button on a new-mail notification, acting on its message.
enum NoticeAction {
  archive('archive', 'Archive'),
  read('read', 'Mark as read'),
  delete('delete', 'Delete');

  const NoticeAction(this.key, this.label);

  final String key;
  final String label;

  /// The id the system hands back for this button on [messageId]'s
  /// notification (also its Windows arguments).
  String idFor(MessageId messageId) => '$key:${messageId.value}';

  /// The buttons [accountId]'s mail can have: Archive only with an
  /// archive folder, Delete only with a Trash (never deletes for good).
  static List<NoticeAction> availableIn(MailStore store, AccountId accountId) =>
      [
        if (MailActions.archiveFolder(store, accountId) != null) archive,
        read,
        if (_trash(store, accountId) != null) delete,
      ];

  /// The button and message of an action id, or null for anything else.
  static ({NoticeAction action, MessageId messageId})? parse(String? id) {
    final match = _id.firstMatch(id ?? '');
    if (match == null) return null;
    return (
      action: values.byName(match[1]!),
      messageId: MessageId(int.parse(match[2]!)),
    );
  }

  static final _id = RegExp(r'^(archive|read|delete):([0-9]{1,15})$');

  static StoredMailbox? _trash(MailStore store, AccountId accountId) =>
      store.mailboxes.bySpecialUse(accountId, SpecialUse.trash);
}

/// Carries out notification buttons with [MailActions], as the user's
/// own actions: the store changes and the server change is queued.
final class NoticeActions {
  NoticeActions(this._store, this._actions);

  final MailStore _store;
  final MailActions _actions;

  /// Does [action] on [messageId]. Returns the account whose queued change
  /// should reach the server, or null when nothing changed (the message
  /// is gone, already read, already archived, or has nowhere to go).
  AccountId? perform(NoticeAction action, MessageId messageId) {
    final message = _store.messages.byId(messageId);
    if (message == null) return null;
    final accountId = message.accountId;
    switch (action) {
      case NoticeAction.archive:
        final target = MailActions.archiveFolder(_store, accountId);
        if (target == null || target.id == message.mailboxId) return null;
        _actions.move([message], target);
      case NoticeAction.read:
        if (message.flags.seen) return null;
        _actions.markRead([message]);
      case NoticeAction.delete:
        final trash = NoticeAction._trash(_store, accountId);
        if (trash == null || trash.id == message.mailboxId) return null;
        _actions.delete([message]);
    }
    return accountId;
  }
}
