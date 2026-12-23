// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_sort/mail_sort.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_view/mail_view.dart';

import 'message_loader.dart';
import 'sync_lease.dart';

/// Finds the code in new verification mail, so the list can show it
/// without the message being opened. Most servers (Gmail, Outlook) send
/// no preview text, so the text of fresh Codes mail is downloaded
/// (BODY.PEEK: it stays unread; never its attachments, see
/// [MessageLoader.storeText]) from the user's own server, kept, and read
/// on the device. Each message is read once; nothing else is
/// contacted.
final class CodeReader {
  CodeReader(this._store, {DateTime Function()? now, MessageLoader? loader})
    : _now = now ?? DateTime.now,
      _loader = loader ?? MessageLoader(_store);

  final MailStore _store;

  /// Downloads the text alone ([MessageLoader.storeText]): a code is in
  /// the text, and nothing is downloaded that the user didn't open.
  final MessageLoader _loader;
  final DateTime Function() _now;

  /// Mail this new is read first; older verification mail only fills the
  /// places left in a sync.
  static const maxAge = Duration(days: 1);

  /// A verification mail is a few KB; bigger ones are left alone.
  static const maxBytes = 256 * 1024;

  /// Messages read per sync, newest first.
  static const maxMessages = 10;

  /// Messages downloaded per FETCH; between two, a sync's connection may
  /// go to the user's work ([SyncLease]).
  static const perFetch = 3;

  /// Reads new Codes mail in the inbox of [account] over [imap]; returns
  /// how many codes were found. With a [lease], the connection may go to
  /// the user's work between two FETCHes.
  Future<int> read(ImapClient imap, Account account, {SyncLease? lease}) async {
    final inbox = _store.mailboxes.inbox(account.id);
    if (inbox == null) return 0;
    final fresh = _store.messages.codesToRead(
      inbox.id,
      since: _now().subtract(maxAge),
      maxSize: maxBytes,
      limit: maxMessages,
    );
    // Older verification mail (from before the app had it, or after a
    // long time offline) fills the places left, newest first, so the
    // Codes list shows every code in time.
    final waiting = [
      ...fresh,
      if (fresh.length < maxMessages)
        ..._store.messages
            .codesToRead(
              inbox.id,
              since: DateTime.utc(1970),
              maxSize: maxBytes,
              limit: maxMessages,
            )
            .where((m) => !fresh.any((f) => f.id == m.id))
            .take(maxMessages - fresh.length),
    ];
    if (waiting.isEmpty) return 0;
    final byUid = {for (final m in waiting) m.uid: m};
    final selected = imap.selected?.name == inbox.encodedName
        ? imap.selected!
        : await imap.select(inbox.encodedName, readOnly: true);
    if (selected.uidValidity != inbox.syncState.uidValidity) return 0;
    final on = lease ?? SyncLease.fixed(imap);
    final uids = byUid.keys.toList()..sort();
    var found = 0;
    final seen = <MessageId>{};
    for (var i = 0; i < uids.length; i += perFetch) {
      final part = uids.sublist(
        i,
        i + perFetch > uids.length ? uids.length : i + perFetch,
      );
      final structures = await _structures(
        on,
        inbox.encodedName,
        selected.uidValidity,
        part,
      );
      for (final uid in part) {
        final message = byUid[uid];
        final structure = structures[uid];
        if (message == null || structure == null) continue;
        try {
          final imap = await on.resume(inbox.encodedName, selected.uidValidity);
          final raw = await _loader.storeText(imap, message, structure);
          if (raw == null || raw.length > maxBytes) continue;
          final view = MessageView.parse(raw);
          final code =
              VerificationCodes.inMessage(
                message.subject,
                view.body.plainText,
              ) ??
              '';
          _store.messages.setCode(message.id, code);
          seen.add(message.id);
          if (code.isNotEmpty) found++;
        } on MailProtocolException {
          // The connection broke on it: marked as read below, too.
          if (!await on.renew()) rethrow;
        } on Error {
          // An email that can't be read: marked as read below, so it is
          // not tried on every sync.
        }
      }
      on.advanced();
    }
    // Gone from the server, unreadable or larger than it said: not asked again.
    for (final message in waiting) {
      if (!seen.contains(message.id)) _store.messages.setCode(message.id, '');
    }
    return found;
  }

  /// [MessageLoader.structures] of [uids], without those the server gives
  /// in a way that can't be read (it breaks the connection).
  static Future<Map<int, ImapBodyPart>> _structures(
    SyncLease lease,
    String encodedName,
    int uidValidity,
    List<int> uids,
  ) async {
    try {
      final imap = await lease.resume(encodedName, uidValidity);
      return await MessageLoader.structures(imap, uids);
    } on MailProtocolException {
      if (!await lease.renew()) rethrow;
    }
    if (uids.length == 1) return const {};
    return {
      for (final uid in uids)
        ...await _structures(lease, encodedName, uidValidity, [uid]),
    };
  }
}
