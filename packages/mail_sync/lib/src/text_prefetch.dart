// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:math';

import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_view/mail_view.dart';

import 'mail_vectors.dart';
import 'message_loader.dart';

/// "Available offline": how far back the text of mail is downloaded
/// ahead of time ([TextPrefetch]). The last 90 days unless the user
/// chooses otherwise.
enum OfflineRange {
  off(null),
  month(30),
  quarter(90),
  year(366),
  all(null);

  const OfflineRange(this._days);

  final int? _days;

  static const standard = OfflineRange.quarter;

  /// The user's choice, by name.
  static const setting = EnumSetting(
    'offline.range',
    values,
    fallback: standard,
  );

  static OfflineRange read(MailStore store) => setting.read(store.settings);

  /// Whether anything is downloaded ahead of time.
  bool get on => this != off;

  /// The oldest date downloaded, or null for all of it (and when [off]).
  DateTime? since(DateTime now) =>
      _days == null ? null : now.subtract(Duration(days: _days));
}

/// What a run of "Available offline" did ([TextPrefetch]).
final class PrefetchResult {
  const PrefetchResult({
    required this.fetched,
    required this.left,
    required this.stoppedEarly,
    this.unreachable = 0,
  });

  static const none = PrefetchResult(fetched: 0, left: 0, stoppedEarly: false);

  /// Emails whose text was stored in this run.
  final int fetched;

  /// Emails in the range still without their text (for the next run).
  final int left;

  /// Stopped before the end: asked to, or the device's power or network
  /// said so.
  final bool stoppedEarly;

  /// Accounts whose server could not be reached in this run.
  final int unreachable;

  @override
  String toString() =>
      'PrefetchResult($fetched fetched, $left left'
      '${stoppedEarly ? ', stopped' : ''}'
      '${unreachable > 0 ? ', $unreachable unreachable' : ''})';
}

/// "Available offline": downloads the text of recent mail ahead of time,
/// so it reads in full without a connection and the "Found in your mail"
/// pages see all of it. Never an attachment.
///
/// For each email, newest first, in the Inbox, Archive (Gmail's All Mail)
/// and Sent, never Spam or Trash:
///
/// 1. `UID FETCH <uids> (UID BODYSTRUCTURE)` in the folder opened
///    read-only (EXAMINE): its structure, a few hundred bytes;
/// 2. `UID FETCH <uid> (UID BODY.PEEK[HEADER] BODY.PEEK[1.1] ...)`: its
///    header and only its text/plain and text/html parts, at most
///    [TextParts.maxPartBytes] each, with an invitation's text/calendar
///    part and a report's status part ([TextParts.wanted],
///    [MessageLoader.storeText]). BODY.PEEK, so nothing is marked read.
///
/// No attachment, inline image, forwarded message or other file is ever
/// asked for; their names, types and sizes come from the structure and
/// are kept as the email's list of files ([FilePart.storedHeader]), each
/// downloaded only when the user opens the email or the file. The text
/// is stored in the encrypted store as a body of its own kind
/// ([MessageRepository.saveBody] with `textOnly`), indexed for search,
/// and its vector made again from it.
final class TextPrefetch {
  TextPrefetch(this._store, {this.vectors, MessageLoader? loader})
    : _loader = loader ?? MessageLoader(_store, vectors: vectors);

  final MailStore _store;
  final MessageLoader _loader;

  /// Makes the email's vector again from its text.
  final MailVectors? vectors;

  /// Messages whose structure is asked for at once.
  static const structureBatch = 25;

  /// Emails the server describes in a way that can't be read, as `id:uid`
  /// (ids are used again): not asked for again.
  static const unreadableSetting = StringListSetting('offline.unreadable');

  /// Most emails kept in [unreadableSetting], the latest found.
  static const maxUnreadableKept = 500;

  /// Where an account's mail is downloaded from: its inbox, archive (and
  /// Gmail's All Mail) and Sent. Never Spam, Trash, Drafts or the app's
  /// own folder.
  List<StoredMailbox> mailboxesOf(AccountId accountId) => [
    for (final m in _store.mailboxes.forAccount(accountId))
      if (m.isInbox ||
          m.specialUse == SpecialUse.archive ||
          m.specialUse == SpecialUse.all ||
          m.specialUse == SpecialUse.sent)
        if (!m.isAppData) m,
  ];

  /// The next [limit] emails of [accountId] to download the text of:
  /// those without a body, received since [since] (all with null), the
  /// newest first across its folders, leaving out [skip] and those that
  /// can't be read ([unreadableSetting]).
  List<StoredMessage> next(
    AccountId accountId, {
    DateTime? since,
    int limit = 10,
    Set<MessageId> skip = const {},
  }) {
    final left = {...skip, ..._unreadable()};
    final all = [
      for (final mailbox in mailboxesOf(accountId))
        ..._store.messages.withoutBody(
          mailbox.id,
          since: since,
          limit: limit,
          skip: left,
        ),
    ]..sort((a, b) => b.receivedAt.compareTo(a.receivedAt));
    return all.take(limit).toList();
  }

  /// How many emails of [accountId] since [since] still have no body.
  int left(AccountId accountId, {DateTime? since}) =>
      _store.messages.countWithoutBody([
        for (final m in mailboxesOf(accountId)) m.id,
      ], since: since);

  /// Downloads the text of [messages] (all of one account) with [imap],
  /// one email at a time, stopping before the next one when [stop] says
  /// so (the user's work or a sync waits for the connection). Adds the
  /// emails stored to [stored], and those that can't be downloaded (gone
  /// from the server, no structure, a header too large, an answer that
  /// can't be read) to [skipped].
  ///
  /// Throws [MailProtocolException] on an answer that can't be read, which
  /// breaks the connection. Unless the email at fault is in [skipped] by
  /// then, it is one of several asked for at once: ask for each alone.
  Future<void> fetch(
    ImapClient imap,
    List<StoredMessage> messages, {
    required Set<MessageId> stored,
    required Set<MessageId> skipped,
    bool Function()? stop,
  }) async {
    final byFolder = <MailboxId, List<StoredMessage>>{};
    for (final m in messages) {
      byFolder.putIfAbsent(m.mailboxId, () => []).add(m);
    }
    for (final MapEntry(key: mailboxId, value: list) in byFolder.entries) {
      if (stop?.call() ?? false) break;
      final mailbox = _store.mailboxes.byId(mailboxId);
      if (mailbox == null) continue;
      final selected = imap.selected?.name == mailbox.encodedName
          ? imap.selected!
          : await imap.select(mailbox.encodedName, readOnly: true);
      if (selected.uidValidity != mailbox.syncState.uidValidity) {
        // The folder was reset: the next sync rebuilds it.
        skipped.addAll(list.map((m) => m.id));
        continue;
      }
      for (var i = 0; i < list.length; i += structureBatch) {
        if (stop?.call() ?? false) return;
        final chunk = list.sublist(
          i,
          (i + structureBatch).clamp(0, list.length),
        );
        final Map<int, ImapBodyPart> structures;
        try {
          structures = await MessageLoader.structures(imap, [
            for (final m in chunk) m.uid,
          ]);
        } on MailProtocolException {
          if (chunk.length == 1) _skipUnreadable(chunk.single, skipped);
          rethrow;
        }
        for (final (j, message) in chunk.indexed) {
          // At least one email per batch, so it always moves on.
          if (j > 0 && (stop?.call() ?? false)) return;
          final structure = structures[message.uid];
          if (structure == null) {
            skipped.add(message.id);
            continue;
          }
          try {
            if (await _loader.storeText(imap, message, structure) != null) {
              stored.add(message.id);
            } else {
              skipped.add(message.id);
            }
          } on MailProtocolException {
            _skipUnreadable(message, skipped);
            rethrow;
          } on FormatException {
            // Parsing failed, the connection is fine: go on.
            _skipUnreadable(message, skipped);
          } on Error {
            _skipUnreadable(message, skipped);
          }
        }
      }
    }
  }

  void _skipUnreadable(StoredMessage message, Set<MessageId> skipped) {
    skipped.add(message.id);
    final kept = unreadableSetting.read(_store.settings);
    unreadableSetting.write(_store.settings, [
      ...kept.skip(max(0, kept.length + 1 - maxUnreadableKept)),
      '${message.id.value}:${message.uid}',
    ]);
  }

  /// The emails of [unreadableSetting] still here.
  Set<MessageId> _unreadable() => {
    for (final entry in unreadableSetting.read(_store.settings))
      if (entry.split(':') case [final id, final uid])
        if (int.tryParse(id) case final id?)
          if (_store.messages.byId(MessageId(id)) case final message?
              when '${message.uid}' == uid)
            message.id,
  };
}
