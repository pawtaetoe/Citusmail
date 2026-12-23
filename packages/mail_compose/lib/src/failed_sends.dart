// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:mail_store/mail_store.dart';
import 'package:mail_view/mail_view.dart';

import 'draft.dart';
import 'draft_store.dart';

/// Messages that could not be sent (sent at once, after the undo delay,
/// at a scheduled time, or tried again from the outbox): telling the user
/// once, and taking one back to fix it. Never one the SMTP server
/// accepted (only its copy in Sent is missing): sent again, it would
/// arrive twice.
final class FailedSends {
  FailedSends(this._store) : _drafts = DraftStore(_store);

  final MailStore _store;
  final DraftStore _drafts;

  /// Failed sends the user has not been told about yet. Each is returned
  /// once (the mark is written in the same transaction), also when the
  /// app and the background check look at the same time.
  List<OutboxEntry> claim() => _store.transaction(() {
    final claimed = <OutboxEntry>[];
    for (final entry in _store.outbox.sends()) {
      final action = entry.action as SendAction;
      if (entry.state != OutboxState.failed ||
          action.smtpAccepted ||
          action.failureNoticed) {
        continue;
      }
      _store.outbox.updateAction(entry.id, action.withFailureNoticed(true));
      claimed.add(entry);
    }
    return claimed;
  });

  /// Tries [entry] again; a new failure is told about again. For a sent
  /// message, saving its copy in Sent is tried at once.
  void retry(OutboxEntry entry) => _store.transaction(() {
    final current = _store.outbox.byId(entry.id);
    if (current?.action case final SendAction action) {
      _store.outbox.updateAction(entry.id, action.withFailureNoticed(false));
      if (action.smtpAccepted) _store.outbox.reschedule([entry.id], null);
    }
    _store.outbox.retryFailed(entry.id);
  });

  /// Takes [entry] out of the outbox to keep writing it: its draft is
  /// saved on the device. Null if it is no longer failed, was sent after
  /// all, or was queued without its draft.
  Draft? edit(OutboxEntry entry) => _store.transaction(() {
    final current = _store.outbox.byId(entry.id);
    if (current == null || current.state != OutboxState.failed) return null;
    if (current.action case SendAction(smtpAccepted: true)) return null;
    final draft = draftOf(current);
    if (draft == null || !_store.outbox.discardFailed(entry.id)) return null;
    return _drafts.save(draft);
  });

  /// The draft [entry] was sent from, with its attachments (read back
  /// from the queued message), or null if it was queued without it.
  static Draft? draftOf(OutboxEntry entry) {
    final action = entry.action;
    if (action is! SendAction) return null;
    final content = action.schedule?.draft ?? action.draft;
    if (content == null) return null;
    final data = entry.data;
    final attachments = data == null
        ? const <DraftAttachment>[]
        : [
            for (final a in MessageView.parse(data).attachments)
              DraftAttachment(
                fileName: a.fileName,
                mimeType: a.mimeType,
                bytes: a.bytes(),
              ),
          ];
    return Draft.decodeContent(
      content,
      id: 0,
      accountId: entry.accountId,
      attachments: attachments,
    ).copyWith(clearId: true);
  }
}
