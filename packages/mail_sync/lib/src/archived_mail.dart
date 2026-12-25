// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';

import 'mailbox_synchronizer.dart';
import 'sync_lease.dart';

/// Keeps mail archived elsewhere on the device.
///
/// Gmail's All Mail repeats every other folder, so it is not synced in the
/// background ([StoredMailbox.isView]) and nothing is stored twice. But
/// archived Gmail mail is *only* in All Mail: when a message leaves the
/// inbox on another device, it would leave this device too, and no longer
/// turn up in search. So the Message-IDs of messages that leave an
/// ordinary folder are noted, and on the next full sync those that are in
/// no other stored folder are looked up in All Mail, and their summaries
/// stored there. Mail deleted for good is not in All Mail, and is simply
/// not found.
final class ArchivedMail {
  ArchivedMail(this._store, this._mailboxSync);

  final MailStore _store;
  final MailboxSynchronizer _mailboxSync;

  /// Most messages looked up per full sync; the rest wait for the next.
  static const maxPerSync = 50;

  /// Most noted messages kept waiting.
  static const maxWaiting = 500;

  /// The Message-IDs waiting to be looked up, per account.
  static JsonListSetting _waitingFor(AccountId accountId) =>
      JsonListSetting(OwnedSettings.ofAccount('sync.archived', accountId));

  /// Notes what [results] removed from the account's ordinary folders
  /// (not All Mail, Starred, Important, Trash or Junk), when it has an
  /// All Mail folder.
  void note(Account account, Map<MailboxId, MailboxSyncResult> results) {
    if (_allMail(account) == null) return;
    final ids = <String>[];
    for (final MapEntry(key: mailboxId, value: result) in results.entries) {
      if (result.removedMessageIds.isEmpty) continue;
      final use = _store.mailboxes.byId(mailboxId)?.specialUse;
      if (use != null &&
          (StoredMailbox.copyUses.contains(use.name) ||
              use == SpecialUse.trash ||
              use == SpecialUse.junk)) {
        continue;
      }
      ids.addAll(result.removedMessageIds);
    }
    if (ids.isEmpty) return;
    _write(account, {..._waiting(account), ...ids}.toList());
  }

  /// Looks the waiting messages up in All Mail over [imap] and stores
  /// those found. Returns how many were stored. With a [lease], the
  /// connection may go to the user's work between two searches and two
  /// FETCHes.
  Future<int> find(ImapClient imap, Account account, {SyncLease? lease}) async {
    final allMail = _allMail(account);
    final waiting = _waiting(account);
    if (allMail == null || waiting.isEmpty) {
      if (waiting.isNotEmpty) _waitingFor(account.id).clear(_store.settings);
      return 0;
    }
    final ordinary = [
      for (final m in _store.mailboxes.forAccount(account.id))
        if (m.id == allMail.id || !m.isView) m,
    ];
    final later = waiting.skip(maxPerSync).toList();
    // Moved to another folder, or already there: nothing to look up.
    final now = [
      for (final id in waiting.take(maxPerSync))
        if (!ordinary.any(
          (m) => _store.messages.byMessageId(m.id, id).isNotEmpty,
        ))
          id,
    ];
    if (now.isEmpty) {
      _write(account, later);
      return 0;
    }
    final selected = await imap.select(allMail.encodedName, readOnly: true);
    final known = allMail.syncState.uidValidity;
    if (known != null && known != selected.uidValidity) {
      // The folder was reset: opening it syncs it afresh anyway.
      _waitingFor(account.id).clear(_store.settings);
      return 0;
    }
    final on = lease ?? SyncLease.fixed(imap);
    final uids = <int>{};
    for (final id in now) {
      final client = await on.resume(allMail.encodedName, selected.uidValidity);
      uids.addAll(
        (await client.uidSearch(SearchCriteria.header('Message-ID', '<$id>')))
            .matches
            .toList(),
      );
      on.advanced();
    }
    final stored = uids.isEmpty
        ? 0
        : await _mailboxSync.fetchUids(
            await on.resume(allMail.encodedName, selected.uidValidity),
            allMail,
            (uids.toList()..sort()),
            lease: on,
          );
    _write(account, later);
    return stored;
  }

  StoredMailbox? _allMail(Account account) {
    final folder = _store.mailboxes.bySpecialUse(account.id, SpecialUse.all);
    return folder != null && folder.selectable ? folder : null;
  }

  List<String> _waiting(Account account) =>
      _waitingFor(account.id).read(_store.settings);

  void _write(Account account, List<String> ids) {
    if (ids.isEmpty) {
      _waitingFor(account.id).clear(_store.settings);
      return;
    }
    final kept = ids.length > maxWaiting
        ? ids.sublist(ids.length - maxWaiting)
        : ids;
    _waitingFor(account.id).write(_store.settings, kept);
  }
}
