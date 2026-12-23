// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:typed_data';

import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_view/mail_view.dart';

import 'draft.dart';
import 'outgoing.dart';
import 'sign_off_header.dart';

/// Where a draft ended up when the compose window closed.
enum DraftOutcome {
  /// Nothing was written; nothing kept.
  discarded,

  /// A saved draft opened and closed as it was; its copy on the server
  /// stays.
  unchanged,

  /// Queued for the server's Drafts folder (it goes there with the next
  /// sync, also when offline now).
  savedToServer,

  /// The account has no Drafts folder: kept on this device.
  keptOnDevice,
}

/// Drafts while they are written (saved on the device every few seconds)
/// and after (moved to the server's Drafts folder).
final class DraftStore {
  DraftStore(this._store, {this.messages = const OutgoingMessages()});

  final MailStore _store;
  final OutgoingMessages messages;

  /// Saves [draft] on the device and returns it with its id.
  Draft save(Draft draft) {
    final id = _store.drafts.save(
      id: draft.id,
      accountId: draft.accountId,
      content: draft.encodeContent(),
      savedMessageId: draft.savedMessageId,
      attachments: [
        for (final a in draft.attachments)
          StoredDraftAttachment(
            fileName: a.fileName,
            mimeType: a.mimeType,
            data: a.bytes,
          ),
      ],
    );
    return draft.copyWith(id: id);
  }

  Draft? load(int id) {
    final stored = _store.drafts.byId(id);
    if (stored == null) return null;
    return Draft.decodeContent(
      stored.content,
      id: stored.id,
      accountId: stored.accountId,
      savedMessageId: stored.savedMessageId,
      attachments: [
        for (final a in _store.drafts.attachments(id))
          DraftAttachment(
            fileName: a.fileName,
            mimeType: a.mimeType,
            bytes: a.data,
          ),
      ],
    );
  }

  /// Drafts still on the device: left from a crash (a draft is moved to
  /// the server when its window closes), or [keptOnDevice].
  List<Draft> onDevice() => [
    for (final stored in _store.drafts.all()) ?load(stored.id),
  ];

  /// Whether [accountId] has a Drafts folder on its server. Without one,
  /// closed drafts stay on the device ([keptOnDevice]).
  bool hasDraftsFolder(AccountId accountId) =>
      _store.mailboxes.bySpecialUse(accountId, SpecialUse.drafts) != null;

  /// The folders a draft change in [accountId] touches on the server:
  /// all a sync after it needs to look at (its Drafts folder, if any).
  Map<AccountId, Set<MailboxId>> foldersOf(AccountId accountId) => {
    accountId: {
      ?_store.mailboxes.bySpecialUse(accountId, SpecialUse.drafts)?.id,
    },
  };

  /// The drafts of [accountId] on the device, oldest first: for an
  /// account without a Drafts folder, every draft it keeps.
  List<Draft> keptOnDevice(AccountId accountId) => [
    for (final stored in _store.drafts.forAccount(accountId)) ?load(stored.id),
  ];

  /// How many drafts each account without a Drafts folder keeps on the
  /// device (accounts with none are left out).
  Map<AccountId, int> keptOnDeviceCounts() => {
    for (final MapEntry(key: id, :value)
        in _store.drafts.countsByAccount().entries)
      if (!hasDraftsFolder(id)) id: value,
  };

  /// The compose window closed: an empty draft is dropped (with its older
  /// server copy); anything else goes to the server's Drafts folder,
  /// replacing its older copy there.
  DraftOutcome close(Draft draft) {
    if (draft.isEmpty) {
      discard(draft);
      return DraftOutcome.discarded;
    }
    final account = _store.accounts.byId(draft.accountId);
    final folder = account == null
        ? null
        : _store.mailboxes.bySpecialUse(account.id, SpecialUse.drafts);
    if (account == null || folder == null) {
      save(draft);
      return DraftOutcome.keptOnDevice;
    }
    final built = messages.forDraftsFolder(draft, account);
    final savedId = _removableId(draft);
    _store.transaction(() {
      // The old copy goes only once the new one is stored.
      _store.outbox.enqueue(
        account.id,
        AppendAction(
          mailboxId: folder.id,
          flags: const [r'\Draft', r'\Seen'],
          replaces: copyToReplace(draft),
          replacesId: savedId,
        ),
        data: built.bytes,
      );
      if (savedId != null) _hideCopy(folder, savedId);
      if (draft.id case final id?) _store.drafts.delete(id);
    });
    return DraftOutcome.savedToServer;
  }

  /// Throws the draft away, on the device and in the Drafts folder (a
  /// copy without a Message-ID goes to Trash).
  void discard(Draft draft) => _store.transaction(() {
    if (draft.id case final id?) _store.drafts.delete(id);
    final folder = _store.mailboxes.bySpecialUse(
      draft.accountId,
      SpecialUse.drafts,
    );
    final savedId = _removableId(draft);
    if (folder != null && savedId != null) {
      _store.outbox.enqueue(
        draft.accountId,
        RemoveDraftAction(mailboxId: folder.id, messageId: savedId),
      );
      _hideCopy(folder, savedId);
    }
    if (copyToReplace(draft) case final copy?) {
      _store.outbox.enqueue(
        draft.accountId,
        DeleteAction(
          mailboxId: copy.mailboxId,
          uidValidity: copy.uidValidity,
          uids: [copy.uid],
        ),
      );
      _store.messages.removeUids(copy.mailboxId, [copy.uid]);
    }
  });

  /// The copy of [draft] without a Message-ID that a newer one replaces,
  /// if it is in a folder of the account the draft is from.
  DraftCopy? copyToReplace(Draft draft) {
    final copy = draft.savedCopy;
    if (copy == null) return null;
    final folder = _store.mailboxes.byId(copy.mailboxId);
    return folder?.accountId == draft.accountId ? copy : null;
  }

  /// Moves every draft left on the device to the server (after a crash).
  int moveLeftoversToServer() {
    var moved = 0;
    for (final draft in onDevice()) {
      if (close(draft) == DraftOutcome.savedToServer) moved++;
    }
    return moved;
  }

  /// A message from the Drafts folder, to continue writing it. The copy in
  /// the folder is replaced when the draft is saved or sent.
  Draft fromDraftsFolder(StoredMessage message, Uint8List raw) {
    final view = MessageView.parse(raw);
    final parsed = view.message;
    final whole = view.isHtml ? view.body.plainText : (parsed.plainText ?? '');
    final text = _splitAtSignOff(
      whole,
      SignOffHeader.decode(parsed.headers.value(SignOffHeader.name)),
    );
    final messageId = parsed.messageId ?? message.messageId ?? '';
    final uidValidity = _store.mailboxes
        .byId(message.mailboxId)
        ?.syncState
        .uidValidity;
    return Draft(
      accountId: message.accountId,
      to: parsed.to,
      cc: parsed.cc,
      bcc: parsed.bcc,
      subject: parsed.subject ?? '',
      body: text.body,
      signOff: text.signOff,
      quote: text.quote,
      attachments: [
        for (final a in view.attachments)
          DraftAttachment(
            fileName: a.fileName,
            mimeType: a.mimeType,
            bytes: a.bytes(),
          ),
      ],
      inReplyTo: parsed.inReplyTo.firstOrNull,
      references: parsed.references,
      // Empty for one without an id, which still is on the server.
      savedMessageId: messageId,
      savedCopy: messageId.isEmpty && uidValidity != null
          ? DraftCopy(
              mailboxId: message.mailboxId,
              uidValidity: uidValidity,
              uid: message.uid,
            )
          : null,
    );
  }

  /// [text] split at the sign-off it was written with: the one its
  /// private header names (a saved one as it is now, if unchanged), or
  /// else, for a draft without one, the first of the user's sign-offs in
  /// it. Above it is what they wrote, below it the quote.
  ({String body, SignOff? signOff, String quote}) _splitAtSignOff(
    String text,
    ({SignOff? signOff})? marked,
  ) {
    final saved = _store.signOffs.all();
    if (marked == null) return Draft.split(text, saved);
    final noted = marked.signOff;
    if (noted == null) return (body: text, signOff: null, quote: '');
    final split = Draft.split(text, [noted]);
    // Changed in another app: look for the user's sign-offs instead.
    if (split.signOff == null) return Draft.split(text, saved);
    final current = noted.isSaved
        ? saved.where((s) => s.id == noted.id && s.block == noted.block)
        : const <SignOff>[];
    return (
      body: split.body,
      signOff:
          current.firstOrNull ??
          SignOff.oneOff(text: noted.text, separator: noted.separator),
      quote: split.quote,
    );
  }

  /// The Message-ID to remove [draft]'s server copy by, if it has one we
  /// could have written.
  static String? _removableId(Draft draft) {
    final id = draft.savedMessageId;
    if (id == null) return null;
    try {
      RemoveDraftAction.checkId(id);
      return id;
    } on ArgumentError {
      return null;
    }
  }

  /// Hides the copy [messageId] in [folder] from the local cache at once
  /// (the server confirms on the next sync).
  void _hideCopy(StoredMailbox folder, String messageId) {
    final cached = _store.messages
        .list(MessageQuery(mailboxIds: [folder.id], limit: 500))
        .where((m) => m.messageId == messageId && m.flags.draft)
        .map((m) => m.uid)
        .toList();
    if (cached.isNotEmpty) _store.messages.removeUids(folder.id, cached);
  }
}
