// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:typed_data';

import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_sort/mail_sort.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_view/mail_view.dart';

import 'mail_vectors.dart';
import 'sync_lease.dart';

/// Why a message body could not be downloaded.
enum BodyProblem {
  /// Larger than [MessageLoader.maxMessageBytes].
  tooLarge,

  /// No longer on the server (deleted or moved elsewhere).
  gone,

  /// The folder was reset on the server; a sync will rebuild it.
  folderChanged,
}

final class BodyUnavailableException implements Exception {
  const BodyUnavailableException(this.problem);

  final BodyProblem problem;

  @override
  String toString() => 'BodyUnavailableException(${problem.name})';
}

/// Downloads messages into the encrypted store and indexes their text
/// for search: whole when the user opens one ([load]), their text alone
/// otherwise ([loadText], [storeText]: never an attachment). Uses
/// BODY.PEEK, so nothing is marked read on the server by itself.
final class MessageLoader {
  MessageLoader(
    this._store, {
    this.maxMessageBytes = 50 * 1024 * 1024,
    this.vectors,
  });

  final MailStore _store;

  /// The email's vector is made again from its body once downloaded.
  final MailVectors? vectors;

  /// Bigger messages are not downloaded whole.
  final int maxMessageBytes;

  /// The stored body of [messageId], downloading it with [imap] first if
  /// needed: also when only its text is stored ("Available offline"),
  /// as the whole message replaces it.
  Future<Uint8List> load(ImapClient imap, MessageId messageId) async {
    final cached = _store.messages.fullBody(messageId);
    if (cached != null) {
      findCode(messageId, cached);
      return cached;
    }

    final message = _store.messages.byId(messageId);
    if (message == null) throw const BodyUnavailableException(BodyProblem.gone);
    if (message.size > maxMessageBytes) {
      throw const BodyUnavailableException(BodyProblem.tooLarge);
    }
    final mailbox = _store.mailboxes.byId(message.mailboxId);
    if (mailbox == null) throw const BodyUnavailableException(BodyProblem.gone);

    final selected = imap.selected?.name == mailbox.encodedName
        ? imap.selected!
        : await imap.select(mailbox.encodedName, readOnly: true);
    if (selected.uidValidity != mailbox.syncState.uidValidity) {
      throw const BodyUnavailableException(BodyProblem.folderChanged);
    }

    final fetched = await imap.uidFetch(
      SequenceSet.of([message.uid]),
      FetchItems(fullMessage: true),
    );
    final raw = fetched.messages
        .where((m) => m.uid == message.uid)
        .map((m) => m.sections[''])
        .nonNulls
        .firstOrNull;
    if (raw == null) throw const BodyUnavailableException(BodyProblem.gone);
    if (raw.length > maxMessageBytes) {
      throw const BodyUnavailableException(BodyProblem.tooLarge);
    }

    final view = MessageView.parse(raw);
    _store.messages.saveBody(
      messageId,
      raw,
      searchableText: view.searchableText,
    );
    findCode(messageId, raw, view: view);
    // Never fails the download: the vector waits for the backfill then.
    try {
      await vectors?.bodyStored(messageId);
    } on Object {
      // Made again later.
    }
    if (message.hasAttachments) {
      // The reader's list of files, for the attachments page.
      _store.messages.setHeader(messageId, FilePart.storedHeader, [
        for (final f in FilePart.listFromView(view)) f.encode(),
      ]);
    }
    return raw;
  }

  /// The stored body of [messageId] for what nobody opened (reading
  /// ahead for the "Found in your mail" pages, the AI features): any
  /// body stored, else its text alone, downloaded with [imap] through
  /// [storeText]: never the whole message, never an attachment.
  Future<Uint8List> loadText(ImapClient imap, MessageId messageId) async {
    final cached = _store.messages.body(messageId);
    if (cached != null) {
      findCode(messageId, cached);
      return cached;
    }
    final message = _store.messages.byId(messageId);
    if (message == null) throw const BodyUnavailableException(BodyProblem.gone);
    final mailbox = _store.mailboxes.byId(message.mailboxId);
    if (mailbox == null) throw const BodyUnavailableException(BodyProblem.gone);
    final selected = imap.selected?.name == mailbox.encodedName
        ? imap.selected!
        : await imap.select(mailbox.encodedName, readOnly: true);
    if (selected.uidValidity != mailbox.syncState.uidValidity) {
      throw const BodyUnavailableException(BodyProblem.folderChanged);
    }
    final structure = (await structures(imap, [message.uid]))[message.uid];
    if (structure == null) {
      throw const BodyUnavailableException(BodyProblem.gone);
    }
    final raw = await storeText(imap, message, structure);
    if (raw == null) throw const BodyUnavailableException(BodyProblem.gone);
    return raw;
  }

  /// The BODYSTRUCTURE of [uids] in the folder selected on [imap] (a few
  /// hundred bytes each; nothing is downloaded or marked read), by UID.
  static Future<Map<int, ImapBodyPart>> structures(
    ImapClient imap,
    List<int> uids,
  ) async {
    if (uids.isEmpty) return const {};
    final fetched = await imap.uidFetch(
      SequenceSet.of(uids),
      FetchItems(bodyStructure: true),
    );
    return {
      for (final f in fetched.messages)
        if (f.uid case final uid? when f.bodyStructure != null)
          uid: f.bodyStructure!,
    };
  }

  /// [structures] of [uids] in the folder [encodedName], without those the
  /// server gives in a way that can't be read (it breaks the connection):
  /// each of them goes to [unreadable].
  static Future<Map<int, ImapBodyPart>> readableStructures(
    SyncLease lease,
    String encodedName,
    int uidValidity,
    List<int> uids, {
    void Function(int uid)? unreadable,
  }) async {
    final imap = await lease.resume(encodedName, uidValidity);
    try {
      return await structures(imap, uids);
    } on MailProtocolException {
      if (!await lease.renew()) rethrow;
    }
    if (uids.length == 1) {
      unreadable?.call(uids.single);
      return const {};
    }
    return {
      for (final uid in uids)
        ...await readableStructures(lease, encodedName, uidValidity, [
          uid,
        ], unreadable: unreadable),
    };
  }

  /// Downloads the text of [message] (in the folder selected on [imap]),
  /// whose BODYSTRUCTURE is [structure], and stores it as its text alone
  /// ([MessageRepository.saveBody] with `textOnly`): one
  /// `UID FETCH <uid> (UID BODY.PEEK[HEADER] BODY.PEEK[<part>] ...)` with
  /// only the parts [TextParts.wanted] picks (text/plain and text/html,
  /// an invitation's text/calendar, a report's status). BODY.PEEK: it
  /// stays unread. Its files are listed from [structure]
  /// ([FilePart.storedHeader]), never downloaded. Returns the body now
  /// stored (the whole message if it was opened meanwhile), or null when
  /// the server no longer has it or its header is too large.
  Future<Uint8List?> storeText(
    ImapClient imap,
    StoredMessage message,
    ImapBodyPart structure,
  ) async {
    final wanted = TextParts.wanted(structure);
    final fetched = await imap.uidFetch(
      SequenceSet.of([message.uid]),
      FetchItems(header: true, sections: [for (final p in wanted) p.section]),
    );
    final got = fetched.messages.where((m) => m.uid == message.uid).firstOrNull;
    final header = got?.sections['HEADER'];
    if (got == null ||
        header == null ||
        header.length > TextParts.maxHeaderBytes) {
      return null;
    }
    final parts = <String, Uint8List>{
      for (final p in wanted)
        if (got.sections[p.section] case final bytes?
            when bytes.length <= TextParts.maxCalendarBytes)
          p.section: bytes,
    };
    final raw = TextParts.assemble(header, structure, parts);
    final view = MessageView.parse(raw);
    // Its files, from the structure: listed, never downloaded.
    final files = FilePart.listFromImap(structure);
    if (files.isNotEmpty || message.hasAttachments) {
      _store.messages.setHeader(message.id, FilePart.storedHeader, [
        for (final f in files) f.encode(),
      ]);
    }
    if (!_store.messages.saveBody(
      message.id,
      raw,
      searchableText: view.searchableText,
      textOnly: true,
    )) {
      // Opened meanwhile: the whole message is there already.
      return _store.messages.body(message.id);
    }
    findCode(message.id, raw, view: view);
    try {
      await vectors?.bodyStored(message.id);
    } on Object {
      // Made again by the backfill.
    }
    return raw;
  }

  /// A verification email opened without its code found yet (older mail
  /// the code reader skips): the code is read from [raw] now, so the list
  /// shows it from here on.
  void findCode(MessageId messageId, Uint8List raw, {MessageView? view}) {
    final message = _store.messages.byId(messageId);
    if (message == null ||
        message.category != MessageCategory.codes ||
        (message.code?.isNotEmpty ?? false)) {
      return;
    }
    final text = (view ?? MessageView.parse(raw)).body.plainText;
    final code = VerificationCodes.inMessage(message.subject, text);
    if (code != null) _store.messages.setCode(messageId, code);
  }
}

/// Looks up which files messages have, from the server's BODYSTRUCTURE
/// (a few hundred bytes a message; nothing is downloaded and nothing is
/// marked read), for mail synced before the app kept that.
final class FileLookup {
  FileLookup(this._store);

  final MailStore _store;

  /// UIDs asked from the server at once.
  static const _batch = 200;

  /// Records the files of [messageIds] (all of one account) as
  /// [FilePart.storedHeader]. Messages that are gone are skipped.
  Future<void> lookUp(ImapClient imap, List<MessageId> messageIds) async {
    final byFolder = <MailboxId, Map<int, StoredMessage>>{};
    for (final id in messageIds) {
      final m = _store.messages.byId(id);
      if (m != null) byFolder.putIfAbsent(m.mailboxId, () => {})[m.uid] = m;
    }
    for (final MapEntry(key: mailboxId, value: byUid) in byFolder.entries) {
      final mailbox = _store.mailboxes.byId(mailboxId);
      if (mailbox == null) continue;
      final selected = imap.selected?.name == mailbox.encodedName
          ? imap.selected!
          : await imap.select(mailbox.encodedName, readOnly: true);
      if (selected.uidValidity != mailbox.syncState.uidValidity) continue;
      final uids = byUid.keys.toList();
      for (var i = 0; i < uids.length; i += _batch) {
        final fetched = await imap.uidFetch(
          SequenceSet.of(uids.sublist(i, (i + _batch).clamp(0, uids.length))),
          FetchItems(bodyStructure: true),
        );
        for (final f in fetched.messages) {
          final message = byUid[f.uid];
          final structure = f.bodyStructure;
          if (message == null || structure == null) continue;
          _store.messages.setHeader(message.id, FilePart.storedHeader, [
            for (final file in FilePart.listFromImap(structure)) file.encode(),
          ]);
        }
      }
    }
  }
}
