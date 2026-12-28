// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:mail_compose/mail_compose.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_sync/mail_sync.dart';

import '../../../background/background_mail.dart';
import '../../../core/state/notice.dart';
import '../../../core/text/problem_text.dart';
import '../../../services/app_services.dart';
import '../../../services/mail_notifier.dart';
import 'compose_starter.dart';
import 'send_later_times.dart';

/// Mail on its way out: failed sends to retry, edit or delete, and messages
/// scheduled with "Send later" (send now, another time, keep writing,
/// don't send), each keeping its follow-up reminder.
final class OutboxController {
  OutboxController(
    this._services,
    this._followUps,
    this._compose, {
    required this._refresh,
    required this._notify,
  }) : scheduledSends = ScheduledSends(_services.store, _services.sender),
       _failed = FailedSends(_services.store);

  final AppServices _services;

  /// "Remind me if no reply", which follows a message to its new time.
  final FollowUpReminders _followUps;
  final ComposeStarter _compose;

  /// Re-reads the mail screen after a change.
  final VoidCallback _refresh;
  final ShowNotice _notify;

  MailStore get _store => _services.store;

  /// Messages waiting to be sent or failed, oldest first.
  List<OutboxEntry> get outbox => _store.outbox.sends();

  final FailedSends _failed;

  void retrySend(OutboxEntry entry) {
    _failed.retry(entry);
    _services.worker.requestFolderSync(_store.foldersOfQueued([entry.id]));
    _refresh();
  }

  /// Deletes a failed message, with Undo.
  void discardSend(OutboxEntry entry) =>
      _remove(entry, _store.outbox.discardFailed, 'Message deleted.');

  /// Takes a sent message out of the outbox though its copy in Sent is
  /// missing, with Undo.
  void dismissSent(OutboxEntry entry) => _remove(
    entry,
    _store.outbox.dismissSent,
    'It won\'t be saved to your Sent folder.',
  );

  void _remove(OutboxEntry entry, bool Function(int id) remove, String done) {
    final current = _store.outbox.byId(entry.id);
    if (current == null || !remove(entry.id)) return;
    _refresh();
    _notify(
      done,
      undo: () {
        _store.outbox.restore(current);
        _refresh();
      },
    );
  }

  /// Why [entry] can't go out yet: its account waits for its sign-in on
  /// this device. Null when it can.
  String? signInNeeded(OutboxEntry entry) {
    final account = _store.accounts.byId(entry.accountId);
    return account == null || !account.needsSignIn
        ? null
        : 'Sign in to ${account.email} to send it.';
  }

  /// Whether a failed message can go back to compose (one that was sent
  /// can't: it would arrive twice).
  static bool canEdit(OutboxEntry entry) => switch (entry.action) {
    SendAction(smtpAccepted: true) => false,
    SendAction(:final draft, :final schedule) =>
      (schedule?.draft ?? draft) != null,
    _ => false,
  };

  /// Takes a failed message back to compose to fix it (it is kept as a
  /// draft until sent again).
  void editFailed(OutboxEntry entry) {
    final draft = _failed.edit(entry);
    // Not sent: no reminder for it.
    if (draft != null) _followUps.cancel(_messageId(entry) ?? '');
    _refresh();
    if (draft == null) {
      _notify('It\'s no longer in the Outbox.');
      return;
    }
    _compose.show(draft);
  }

  /// Tells the user once about each message that could not be sent, with
  /// a way to open it ([open] is null when it can't go back to compose).
  void announceFailures(
    void Function(String message, VoidCallback? open) show,
  ) {
    for (final entry in _failed.claim()) {
      show(
        problemText(
          '“${MailNotifier.failedSubject(entry)}” wasn\'t sent.',
          entry.lastError ?? '',
        ),
        canEdit(entry) ? () => editFailed(entry) : null,
      );
    }
  }

  /// Messages sent here and not known to be accepted yet.
  final _awaited = <AcceptedSend, PendingSend>{};

  /// Those the user was told wait for a connection.
  final _toldWaiting = <AcceptedSend>{};

  /// Tells the user once the server takes [pending]; [offline] when the
  /// notice of sending it already spoke of the connection.
  void expectSent(PendingSend pending, {bool offline = false}) {
    for (final id in pending.entryIds) {
      final entry = _store.outbox.byId(id);
      if (entry == null || entry.action is! SendAction) continue;
      final send = (id: id, createdAt: entry.createdAt);
      _awaited[send] = pending;
      if (offline) _toldWaiting.add(send);
    }
  }

  /// "Sent" for what the server took, or once "Waiting for a connection"
  /// for what was due and couldn't go.
  void announceProgress(SyncEvent event, void Function(String text) show) {
    final sent = event.accepted.where(_awaited.containsKey).toList();
    for (final send in sent) {
      _awaited.remove(send);
      _toldWaiting.remove(send);
    }
    if (sent.isNotEmpty) show('Sent');
    if (event case AccountSyncFailed(
      failure: SyncFailure(kind: SyncFailureKind.network),
    )) {
      final now = SendLaterTimes.clock();
      final waiting = [
        for (final MapEntry(key: send, value: pending) in _awaited.entries)
          if (pending.accountId == event.accountId &&
              !(pending.scheduledFor ?? pending.undoUntil).isAfter(now) &&
              _store.outbox.byId(send.id)?.createdAt == send.createdAt &&
              !_toldWaiting.contains(send))
            send,
      ];
      if (waiting.isEmpty) return;
      _toldWaiting.addAll(waiting);
      show('$waitingForConnection. Your message is in the Outbox.');
    }
  }

  static const waitingForConnection = 'Waiting for a connection';

  /// Messages scheduled with "Send later".
  final ScheduledSends scheduledSends;

  static const _tooLate =
      'Too late to change: the message is already on its way.';

  /// Sends a scheduled message now (with Undo, which puts it back at its
  /// time).
  void sendScheduledNow(ScheduledSend s) {
    if (signInNeeded(s.entry) case final reason?) {
      _notify(reason);
      return;
    }
    final now = SendLaterTimes.clock();
    final pending = scheduledSends.sendNow(s, now: now);
    if (pending != null) _followScheduled(s, pending, now);
    _refresh();
    if (pending == null) {
      _notify(_tooLate);
      return;
    }
    expectSent(pending);
    _services.worker.syncFoldersAt(
      pending.mailboxesByAccount,
      pending.undoUntil,
    );
    _notify(
      'Sending…',
      undo: () {
        // Back to its time, unless it has started to go out.
        final undone =
            _services.sender.cancel(pending, now: SendLaterTimes.clock()) &&
            _rescheduleDraft(pending.draft, s.at, from: pending);
        _refresh();
        if (!undone) _notify('Too late: the message is on its way.');
      },
    );
  }

  bool _rescheduleDraft(Draft draft, DateTime at, {PendingSend? from}) {
    PendingSend pending;
    try {
      pending = _services.sender.schedule(
        draft,
        at.toLocal(),
        now: SendLaterTimes.clock(),
      );
      _armScheduled(pending);
    } on ArgumentError {
      // Its time has come meanwhile: send it.
      pending = _services.sender.send(draft, now: SendLaterTimes.clock());
      _services.worker.syncFoldersAt(
        pending.mailboxesByAccount,
        pending.undoUntil,
      );
    }
    if (from != null) {
      final sentAt = pending.scheduledFor ?? SendLaterTimes.clock();
      final before = _followUps.find(from.messageId)?.sentAt;
      _followUps.move(
        from.messageId,
        pending.messageId,
        shift: before == null ? Duration.zero : sentAt.difference(before),
      );
    }
    return true;
  }

  /// A scheduled message's follow-up goes with it when it goes out under
  /// a new Message-ID ([pending], sent at its time or [now]), keeping the
  /// time between sending and the reminder.
  void _followScheduled(ScheduledSend s, PendingSend pending, DateTime now) {
    final id = _messageId(s.entry);
    if (id == null) return;
    final sentAt = pending.scheduledFor ?? now;
    _followUps.move(id, pending.messageId, shift: sentAt.difference(s.at));
  }

  /// The Message-ID a queued message was to go out with.
  static String? _messageId(OutboxEntry entry) {
    final data = entry.data;
    return data == null ? null : const MimeParser().parse(data).messageId;
  }

  /// Sends a scheduled message at [at] instead.
  void rescheduleSend(ScheduledSend s, DateTime at, String done) {
    if (signInNeeded(s.entry) case final reason?) {
      _notify(reason);
      return;
    }
    final PendingSend? pending;
    final now = SendLaterTimes.clock();
    try {
      pending = scheduledSends.reschedule(s, at, now: now);
    } on ArgumentError {
      sendScheduledNow(s);
      return;
    }
    if (pending != null) _followScheduled(s, pending, now);
    _refresh();
    if (pending == null) {
      _notify(_tooLate);
      return;
    }
    _armScheduled(pending);
    _notify(done);
  }

  /// Takes a scheduled message back to keep writing it (the schedule
  /// ends; closing the window keeps it as a draft).
  void editScheduled(ScheduledSend s) {
    final draft = scheduledSends.edit(s, now: SendLaterTimes.clock());
    // Not sent: no reminder for it.
    if (draft != null) _followUps.cancel(_messageId(s.entry) ?? '');
    _refresh();
    if (draft == null) {
      _notify(_tooLate);
      return;
    }
    _compose.show(draft);
  }

  /// Doesn't send a scheduled message: it goes to Drafts instead.
  void cancelScheduled(ScheduledSend s) {
    final id = _messageId(s.entry);
    final outcome = scheduledSends.cancel(s, now: SendLaterTimes.clock());
    if (outcome != null) _followUps.cancel(id ?? '');
    _refresh();
    if (outcome == null) {
      _notify(_tooLate);
      return;
    }
    _services.worker.requestFolderSync(
      _services.drafts.foldersOf(s.entry.accountId),
    );
    _notify(
      outcome == DraftOutcome.savedToServer
          ? 'It won\'t be sent. It\'s in Drafts.'
          : 'It won\'t be sent. It\'s kept as a draft on this device.',
    );
  }

  /// A sync at the scheduled time (and on Android, a background check).
  void _armScheduled(PendingSend pending) {
    expectSent(pending);
    _services.worker.syncFoldersAt(
      pending.mailboxesByAccount,
      pending.undoUntil,
    );
    if (pending.scheduledFor case final at?) {
      _services.worker.syncFoldersAt(pending.mailboxesByAccount, at);
    }
    unawaited(BackgroundMail.checkWhenDue(_store));
  }
}
