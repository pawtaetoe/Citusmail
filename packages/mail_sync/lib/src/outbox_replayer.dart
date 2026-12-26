// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:collection';
import 'dart:math';
import 'dart:typed_data';

import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';

import 'send_claim.dart';
import 'sync_lease.dart';

/// Retry delays: 30 s, 1 min, 2 min, ... up to 1 hour, plus up to 10%
/// random jitter so many devices do not retry in lockstep.
final class Backoff {
  Backoff({Random? random}) : _random = random ?? Random();

  final Random _random;

  static const Duration first = Duration(seconds: 30);
  static const Duration longest = Duration(hours: 1);

  Duration after(int attempts) {
    final base = first * pow(2, attempts.clamp(0, 12)).toInt();
    final capped = base > longest ? longest : base;
    return capped + capped * (_random.nextDouble() * 0.1);
  }
}

/// What a replay did.
final class ReplayResult {
  const ReplayResult({this.completed = 0, this.failed = 0, this.deferred = 0});

  final int completed;

  /// Given up: shown to the user.
  final int failed;

  /// Will be retried later.
  final int deferred;

  ReplayResult operator +(ReplayResult other) => ReplayResult(
    completed: completed + other.completed,
    failed: failed + other.failed,
    deferred: deferred + other.deferred,
  );
}

/// Thrown inside the replayer for a problem that retrying cannot fix.
final class _PermanentFailure implements Exception {
  const _PermanentFailure(this.reason);

  final String reason;
}

/// Thrown inside the replayer for a draft while its account has no Drafts
/// folder.
final class _NoDraftsFolder implements Exception {
  const _NoDraftsFolder();
}

/// How one entry went.
enum _Outcome { completed, failed, deferred, later }

/// Thrown inside the replayer when another engine has the send by now.
final class _ClaimLost implements Exception {
  const _ClaimLost();
}

/// Changes put off, which newer ones to the same messages or the same
/// draft must not overtake.
final class _PutOff {
  /// [waiting]: the entries put off before this replay, oldest first.
  _PutOff(Iterable<OutboxEntry> waiting) : _waiting = Queue.of(waiting);

  /// Those not compared with yet.
  final Queue<OutboxEntry> _waiting;

  /// UIDs with a change waiting, by folder and its UIDVALIDITY.
  final _uids = <(MailboxId, int), Set<int>>{};

  /// Message-IDs of the drafts waiting to be stored.
  final _drafts = <String>{};

  void add(OutboxEntry entry) {
    switch (entry.action) {
      case UidAction(:final mailboxId, :final uidValidity, :final uids):
        (_uids[(mailboxId, uidValidity)] ??= {}).addAll(uids);
      case AppendAction():
        if (entry.data case final data?) {
          if (const MimeParser().parse(data).messageId case final id?) {
            _drafts.add(id);
          }
        }
      case RemoveDraftAction() || SendAction():
        break;
    }
  }

  /// Whether [entry] has to wait for an older one; newer ones then wait
  /// for it too. Never a send. Asked oldest first.
  bool holdsBack(OutboxEntry entry) {
    while (_waiting.isNotEmpty && _waiting.first.id < entry.id) {
      add(_waiting.removeFirst());
    }
    final held = switch (entry.action) {
      UidAction(:final mailboxId, :final uidValidity, :final uids) => uids.any(
        (_uids[(mailboxId, uidValidity)] ?? const {}).contains,
      ),
      AppendAction(:final replacesId) => _drafts.contains(replacesId),
      RemoveDraftAction(:final messageId) => _drafts.contains(messageId),
      SendAction() => false,
    };
    if (held) add(entry);
    return held;
  }
}

/// Replays queued actions against the server, oldest first. A change that
/// was put off holds back newer ones to the same messages or draft, and
/// nothing else.
///
/// Every action is idempotent, so replaying one that already reached the
/// server (because the app stopped before removing it from the queue) does
/// no harm: flags are set again, a message already moved or deleted counts
/// as done, and appends are skipped when a message with the same
/// Message-ID is already in the target folder. A message SMTP accepted is
/// marked so before anything else, and never sent again: if its copy
/// can't be saved to Sent, only that is tried again, for as long as it
/// takes ([saveCopyAgainAfter]), and it never counts as a failed send. A
/// draft the server refuses is tried on in the same way: its text is only
/// in the queue.
///
/// Several engines can share one store (two windows, the background
/// check): each claims a message before it sends it ([SendClaim]), so
/// only one does.
///
/// One replay of an account runs at a time: a sync's [replay] does nothing
/// while the user's [replayForUser] runs, and stops before its next entry
/// when one waits, which then goes on where it stopped.
final class OutboxReplayer {
  OutboxReplayer(
    this._store, {
    Backoff? backoff,
    this.maxAttempts = 5,
    this.sendLease = const Duration(minutes: 2),
  }) : _backoff = backoff ?? Backoff();

  final MailStore _store;
  final Backoff _backoff;

  /// After this many failed tries an entry is given up.
  final int maxAttempts;

  /// How long a claim on a send lasts unless renewed ([SendClaim]): the
  /// longest a message waits after a crash while it was sent.
  final Duration sendLease;

  /// How often the copy of a sent message, or a draft, is tried after
  /// [maxAttempts] (the mailbox is full, say): rarely, for each try uploads
  /// it.
  static const saveCopyAgainAfter = Duration(days: 1);

  /// The replay under way, per account.
  final _running = <AccountId, Completer<void>>{};

  /// The user's replays waiting for it, per account.
  final _usersWaiting = <AccountId, int>{};

  /// Replays what is due for [account], for a sync. Connection-level
  /// failures stop the replay (the entry is retried later) and are
  /// rethrown, because the connection can no longer be used.
  ///
  /// Nothing while another replay of the account runs (the user's, which
  /// replays it all); it stops before the next entry when the user's
  /// waits. With a [lease], the connection may go to the user's work
  /// between two entries.
  Future<ReplayResult> replay(
    ImapClient imap,
    Account account, {
    required Future<SmtpClient> Function() smtp,
    DateTime? now,
    SyncLease? lease,
  }) async {
    if (_running.containsKey(account.id)) return const ReplayResult();
    _reviveUnsaved(account.id);
    final on = lease ?? SyncLease.fixed(imap);
    return _alone(
      account.id,
      () => _replay(
        account,
        smtp: smtp,
        now: now,
        imap: () async {
          await on.handOverIfWanted();
          return on.client;
        },
        done: on.advanced,
        stop: (_) => (_usersWaiting[account.id] ?? 0) > 0,
      ),
    );
  }

  /// Replays what is due for [account] now, for the user (a message just
  /// sent, a change just made), outside the account's syncs: after the
  /// replay under way, if any (a sync's stops before its next entry).
  /// Messages due go to the SMTP server first, on its own connection;
  /// then what is due is replayed in order on the IMAP connection
  /// [withImap] gives, if anything is due (it takes one only then).
  /// Failures are handled as in [replay], except that a connection that
  /// fails (offline, a timeout) leaves the entry as it was, not tried:
  /// the sync that follows tries again, and backs off if it must. A
  /// message that may have been sent counts as tried here too.
  ///
  /// The IMAP connection is not held for long: it is given back before a
  /// message that has not been sent yet (it goes to the SMTP server
  /// first, without holding it), and after [holdFor] when [othersWait]
  /// (a sync, the user's other work); the rest follows on a connection
  /// taken again.
  Future<ReplayResult> replayForUser(
    Account account, {
    required Future<SmtpClient> Function() smtp,
    required Future<ReplayResult> Function(
      Future<ReplayResult> Function(ImapClient imap) replay,
    )
    withImap,
    bool Function()? othersWait,
    Duration holdFor = const Duration(milliseconds: 300),
    DateTime? now,
  }) async {
    final id = account.id;
    _usersWaiting[id] = (_usersWaiting[id] ?? 0) + 1;
    var waiting = true;
    void waited() {
      if (!waiting) return;
      waiting = false;
      final left = _usersWaiting[id]! - 1;
      if (left == 0) {
        _usersWaiting.remove(id);
      } else {
        _usersWaiting[id] = left;
      }
    }

    try {
      return await _alone(id, () async {
        waited();
        var result = const ReplayResult();
        while (true) {
          result += await _replay(
            account,
            smtp: smtp,
            now: now,
            backOff: false,
          );
          final due = _store.outbox.due(id, now: now);
          if (due.isEmpty) return result;
          // Queued meanwhile: to the SMTP server first.
          if (due.first.action case SendAction(smtpAccepted: false)) continue;
          var stopped = false;
          result += await withImap((imap) {
            final held = Stopwatch()..start();
            return _replay(
              account,
              smtp: smtp,
              now: now,
              imap: () async => imap,
              backOff: false,
              stop: (entry) => stopped =
                  switch (entry.action) {
                    SendAction(smtpAccepted: false) => true,
                    _ => false,
                  } ||
                  (held.elapsed >= holdFor && (othersWait?.call() ?? false)),
            );
          });
          if (!stopped) return result;
        }
      });
    } finally {
      waited();
    }
  }

  /// Runs [work] as the only replay of [accountId], after the one under
  /// way.
  Future<T> _alone<T>(AccountId accountId, Future<T> Function() work) async {
    for (
      var running = _running[accountId];
      running != null;
      running = _running[accountId]
    ) {
      await running.future;
    }
    final done = _running[accountId] = Completer<void>();
    try {
      return await work();
    } finally {
      _running.remove(accountId);
      done.complete();
    }
  }

  /// Replays the entries due, oldest first, the connection [imap] gives
  /// before each; [done] is told after each, and [stop] asked before
  /// (the rest is left for later). Without [imap], only messages not sent
  /// yet go to the SMTP server (their copy in Sent waits for a replay
  /// with a connection).
  Future<ReplayResult> _replay(
    Account account, {
    required Future<SmtpClient> Function() smtp,
    DateTime? now,
    Future<ImapClient> Function()? imap,
    void Function()? done,
    bool Function(OutboxEntry entry)? stop,
    bool backOff = true,
  }) async {
    var completed = 0, failed = 0, deferred = 0;
    SmtpClient? smtpClient;
    SmtpAuthenticationException? loginRefused;
    Future<SmtpClient> smtpOnce() async {
      // Asked once: more logins could lock the account.
      if (loginRefused case final refused?) throw refused;
      if (smtpClient case final client? when client.isOpen) return client;
      try {
        return smtpClient = await smtp();
      } on SmtpAuthenticationException catch (e) {
        loginRefused = e;
        rethrow;
      }
    }

    final putOff = _PutOff(
      imap == null ? const [] : _store.outbox.putOff(account.id, now: now),
    );
    try {
      for (final due in _store.outbox.due(account.id, now: now)) {
        if (stop?.call(due) ?? false) break;
        final unsent = switch (due.action) {
          SendAction(:final smtpAccepted) => !smtpAccepted,
          _ => false,
        };
        if (imap == null && !unsent) continue;
        if (putOff.holdsBack(due)) continue;
        final client = await imap?.call();
        final claim = unsent
            ? SendClaim.take(_store.outbox, due, lease: sendLease, now: now)
            : null;
        // Another engine sends it, or did.
        if (unsent && claim == null) continue;
        final entry = claim?.entry ?? due;
        final outcome = await _attempt(
          entry,
          backOff: backOff,
          claim: claim,
          () async {
            if (client != null) {
              await _apply(client, account, entry, smtpOnce, claim);
              return true;
            }
            final sent = await _sendOnce(
              entry,
              entry.action as SendAction,
              smtpOnce,
              claim,
            );
            // Without a Sent folder or a draft to remove, it is done.
            return _sentFolder(account, sent) == null && sent.replaces == null;
          },
        );
        if (client != null) done?.call();
        switch (outcome) {
          case _Outcome.completed:
            completed++;
          case _Outcome.failed:
            failed++;
          case _Outcome.deferred:
            deferred++;
            putOff.add(entry);
          case _Outcome.later:
            break;
        }
      }
    } finally {
      await smtpClient?.quit();
    }
    return ReplayResult(
      completed: completed,
      failed: failed,
      deferred: deferred,
    );
  }

  /// Runs [work] for [entry], which returns whether the entry is done
  /// (it is then removed from the queue). Connection-level failures are
  /// rethrown, after the entry was set to be retried later if [backOff].
  /// Whatever fails ends the [claim] on it.
  Future<_Outcome> _attempt(
    OutboxEntry entry,
    Future<bool> Function() work, {
    required bool backOff,
    SendClaim? claim,
  }) async {
    try {
      if (!await work()) return _Outcome.later;
      _store.outbox.complete(entry.id);
      return _Outcome.completed;
    } on Object catch (error) {
      final outcome = claim == null
          ? _failed(entry, error, backOff: backOff)
          // In one step, so no other engine takes the send in between. A
          // claim that was lost: it is up to the engine that has it now.
          : _store.transaction(
              () => claim.release()
                  ? _failed(entry, error, backOff: backOff)
                  : _Outcome.later,
            );
      if (outcome == null) rethrow;
      return outcome;
    } finally {
      claim?.stop();
    }
  }

  /// Records that [entry] failed with [error]. Null when the replay can't
  /// go on: a connection-level failure, or one that isn't about the entry.
  _Outcome? _failed(OutboxEntry entry, Object error, {required bool backOff}) {
    final lastTry = entry.attempts + 1 >= maxAttempts;
    switch (error) {
      case _PermanentFailure(:final reason):
        return _giveUp(entry, reason);
      // Its text is only in the queue: kept until there is a folder.
      case _NoDraftsFolder():
        return _defer(
          entry,
          'the account has no Drafts folder',
          after: saveCopyAgainAfter,
        );
      case ImapAuthenticationException():
        return null;
      // Read again: it may have been sent in this very try.
      case ImapCommandException(:final message)
          when _isSent(_store.outbox.byId(entry.id)):
        return _defer(
          entry,
          'It was sent, but not saved to your Sent folder: $message',
          after: lastTry ? saveCopyAgainAfter : null,
        );
      case ImapCommandException(:final message):
        if (!lastTry && !_isPermanent(error)) return _defer(entry, message);
        return _isDraft(entry.action)
            ? _defer(entry, message, after: saveCopyAgainAfter)
            : _giveUp(entry, message);
      case SmtpRecipientsRejectedException(:final rejected, :final message):
        // 4xx ("try again later", too many messages for now): retried.
        final forNow = rejected.values.every((r) => !r.isPermanentFailure);
        return forNow && !lastTry
            ? _defer(entry, message)
            : _giveUp(entry, message);
      case SmtpMessageTooLargeException(:final message):
        return _giveUp(entry, message);
      case SmtpReplyException(:final reply, :final message):
        return reply.isPermanentFailure || lastTry
            ? _giveUp(entry, message)
            : _defer(entry, message);
      // About sending only: the account's mail still comes in.
      case SmtpAuthenticationException(:final reply, :final message):
        return (reply?.isPermanentFailure ?? true) || lastTry
            ? _giveUp(entry, message)
            : _defer(entry, message);
      // Counted also without [backOff]: each try may be another copy.
      case SmtpUnconfirmedException(:final message):
        if (lastTry) return _giveUp(entry, message);
        _retryLater(entry, message);
        return null;
      case MailException(:final message):
        if (backOff) _retryLater(entry, message); // offline, timeout...
        return null;
      default:
        return null;
    }
  }

  _Outcome _giveUp(OutboxEntry entry, String error) {
    _store.outbox.markFailed(entry.id, error);
    return _Outcome.failed;
  }

  _Outcome _defer(OutboxEntry entry, String error, {Duration? after}) {
    _retryLater(entry, error, after: after);
    return _Outcome.deferred;
  }

  /// The longest UID set in one command, in characters.
  static const maxUidSetLength = 4000;

  /// [uids] as few UID sets as fit in command lines: ranges where the
  /// UIDs run on (`1:500,502,510:900`), and for thousands of scattered
  /// UIDs a few commands of at most [maxUidSetLength] characters, never
  /// one command per message.
  static List<SequenceSet> uidSets(List<int> uids) =>
      SequenceSet.of(uids).split(maxLength: maxUidSetLength);

  void _retryLater(OutboxEntry entry, String error, {Duration? after}) =>
      _store.outbox.retryLater(
        entry.id,
        error,
        DateTime.now().toUtc().add(after ?? _backoff.after(entry.attempts)),
      );

  /// Whether [entry]'s message has been delivered to the SMTP server.
  static bool _isSent(OutboxEntry? entry) => switch (entry?.action) {
    SendAction(:final smtpAccepted) => smtpAccepted,
    _ => false,
  };

  static bool _isDraft(OutboxAction action) => switch (action) {
    AppendAction(:final flags) => flags.contains(r'\Draft'),
    _ => false,
  };

  /// Queues again what earlier versions gave up on though it only has to
  /// be saved: the copy in Sent of a message that was sent (up to 0.6.14),
  /// and a draft whose folder was gone (up to 0.6.19).
  void _reviveUnsaved(AccountId accountId) {
    for (final entry in _store.outbox.all(accountId)) {
      if (entry.state == OutboxState.failed &&
          (_isSent(entry) || (_isDraft(entry.action) && entry.data != null))) {
        _store.outbox.retryFailed(entry.id);
      }
    }
  }

  static bool _isPermanent(ImapCommandException e) => const {
    'NONEXISTENT',
    'TRYCREATE',
    'CANNOT',
    'NOPERM',
    'LIMIT',
  }.contains(e.code?.name);

  Future<void> _apply(
    ImapClient imap,
    Account account,
    OutboxEntry entry,
    Future<SmtpClient> Function() smtp,
    SendClaim? claim,
  ) async {
    switch (entry.action) {
      case final SetFlagsAction a:
        await _selectFor(imap, a);
        for (final uids in uidSets(a.uids)) {
          if (a.add.isNotEmpty) {
            await imap.uidStore(uids, FlagChange.add, a.add.toSet());
          }
          if (a.remove.isNotEmpty) {
            await imap.uidStore(uids, FlagChange.remove, a.remove.toSet());
          }
        }
      case final MoveAction a:
        final target = _mailbox(a.targetMailboxId);
        await _selectFor(imap, a);
        for (final uids in uidSets(a.uids)) {
          await imap.uidMove(uids, target.encodedName);
        }
      case final DeleteAction a:
        final source = await _selectFor(imap, a);
        final trash = _store.mailboxes.bySpecialUse(
          account.id,
          SpecialUse.trash,
        );
        for (final uids in uidSets(a.uids)) {
          if (trash == null || trash.id == source.id) {
            // Already in Trash (or there is none): remove for good.
            await imap.uidStore(uids, FlagChange.add, {r'\Deleted'});
            if (imap.capabilities.has('UIDPLUS')) {
              await imap.uidExpunge(uids);
            }
          } else {
            await imap.uidMove(uids, trash.encodedName);
          }
        }
      case final AppendAction a:
        final target = _isDraft(a)
            ? _draftsFolder(account, a.mailboxId)
            : _mailbox(a.mailboxId);
        await _appendOnce(imap, target, _data(entry), a.flags.toSet());
        await _removeReplaced(imap, a.replaces);
        if (a.replacesId case final id?) {
          try {
            await _removeDraft(imap, target, id);
          } on ImapCommandException {
            // It stays: that never counts against the newer copy.
          }
        }
      case final RemoveDraftAction a:
        await _removeDraft(imap, _mailbox(a.mailboxId), a.messageId);
      case final SendAction a:
        final action = await _sendOnce(entry, a, smtp, claim);
        if (_sentFolder(account, action) case final sent?) {
          await _appendOnce(imap, sent, _data(entry), {r'\Seen'});
        }
        await _removeReplaced(imap, action.replaces);
    }
  }

  /// Hands [action]'s message to the SMTP server under its [claim], unless
  /// there is none (the server accepted it already); returns the action as
  /// it is now.
  Future<SendAction> _sendOnce(
    OutboxEntry entry,
    SendAction action,
    Future<SmtpClient> Function() smtp,
    SendClaim? claim,
  ) async {
    if (claim == null) return action;
    final message = _builtMessage(_data(entry), action);
    final from = _address(action.from);
    final client = await smtp();
    // The device may have slept while connecting.
    if (!claim.renew()) throw const _ClaimLost();
    claim.onLost = () => unawaited(client.close());
    await client.send(message, from: from);
    // Record success before anything else can fail, so a crash or an
    // error saving to Sent never causes a second send.
    return claim.accepted();
  }

  /// Where a copy of [action]'s message goes, if anywhere: when its folder
  /// is gone (renamed on the server, say), to the Sent folder of now.
  StoredMailbox? _sentFolder(Account account, SendAction action) =>
      switch (action.sentMailboxId) {
        final id? =>
          _store.mailboxes.byId(id) ??
              _store.mailboxes.bySpecialUse(account.id, SpecialUse.sent),
        null => null,
      };

  /// Where a draft queued for the folder [id] goes: when that is gone
  /// (renamed on the server, say), to the Drafts folder of now.
  StoredMailbox _draftsFolder(Account account, MailboxId id) =>
      _store.mailboxes.byId(id) ??
      _store.mailboxes.bySpecialUse(account.id, SpecialUse.drafts) ??
      (throw const _NoDraftsFolder());

  /// Selects the action's folder and checks it is the same folder the
  /// action was taken in (same UIDVALIDITY).
  Future<StoredMailbox> _selectFor(ImapClient imap, UidAction action) async {
    final mailbox = _mailbox(action.mailboxId);
    final selected =
        imap.selected?.name == mailbox.encodedName && !imap.selected!.readOnly
        ? imap.selected!
        : await imap.select(mailbox.encodedName);
    if (selected.uidValidity != action.uidValidity) {
      throw const _PermanentFailure(
        'the folder was reset on the server; the action no longer applies',
      );
    }
    return mailbox;
  }

  /// Deletes older copies of a draft: messages in [drafts] with this
  /// Message-ID that are marked as drafts. Without UIDPLUS they stay
  /// flagged as deleted, because a plain EXPUNGE would also remove other
  /// messages someone flagged as deleted.
  Future<void> _removeDraft(
    ImapClient imap,
    StoredMailbox drafts,
    String messageId,
  ) async {
    if (imap.selected?.name != drafts.encodedName || imap.selected!.readOnly) {
      await imap.select(drafts.encodedName);
    }
    await _deleteDrafts(imap, SearchCriteria.header('Message-ID', messageId));
  }

  /// Deletes the older copy [copy] of a draft whose newer one is stored
  /// (or sent): only that message, and only while it is still a draft in
  /// the same folder. If the server refuses, it stays: that never counts
  /// against the newer copy.
  Future<void> _removeReplaced(ImapClient imap, DraftCopy? copy) async {
    final drafts = copy == null ? null : _store.mailboxes.byId(copy.mailboxId);
    if (copy == null || drafts == null) return;
    try {
      final selected =
          imap.selected?.name == drafts.encodedName && !imap.selected!.readOnly
          ? imap.selected!
          : await imap.select(drafts.encodedName);
      if (selected.uidValidity != copy.uidValidity) return;
      final uid = SearchCriteria.uids(SequenceSet.of([copy.uid]));
      if (!await _deleteDrafts(imap, uid)) return;
    } on ImapCommandException {
      return;
    }
    _store.messages.removeUids(drafts.id, [copy.uid]);
  }

  /// Deletes the messages [which] of the selected folder that are marked
  /// as drafts; returns whether there were any.
  Future<bool> _deleteDrafts(ImapClient imap, SearchCriteria which) async {
    final found = (await imap.uidSearch(
      SearchCriteria.and([which, SearchCriteria.draft()]),
    )).matches;
    if (found.isEmpty) return false; // already gone: nothing to do
    await imap.uidStore(found, FlagChange.add, {r'\Deleted'});
    if (imap.capabilities.has('UIDPLUS')) await imap.uidExpunge(found);
    return true;
  }

  /// Appends unless a message with the same Message-ID is already there.
  Future<void> _appendOnce(
    ImapClient imap,
    StoredMailbox target,
    Uint8List data,
    Set<String> flags,
  ) async {
    final messageId = const MimeParser().parse(data).messageId;
    if (messageId != null) {
      if (imap.selected?.name != target.encodedName) {
        await imap.select(target.encodedName, readOnly: true);
      }
      final existing = await imap.uidSearch(
        SearchCriteria.header('Message-ID', messageId),
      );
      if (!existing.matches.isEmpty) return;
    }
    await imap.append(target.encodedName, data, flags: flags);
  }

  StoredMailbox _mailbox(MailboxId id) =>
      _store.mailboxes.byId(id) ??
      (throw const _PermanentFailure('the folder no longer exists'));

  static Uint8List _data(OutboxEntry entry) =>
      entry.data ??
      (throw const _PermanentFailure('the queued message data is missing'));

  static BuiltMessage _builtMessage(Uint8List data, SendAction action) =>
      BuiltMessage(
        bytes: data,
        messageId: const MimeParser().parse(data).messageId ?? '',
        recipients: [for (final r in action.recipients) _address(r)],
      );

  static MailAddress _address(String text) {
    final parsed = const AddressParser().parse(text).mailboxes;
    if (parsed.length != 1) {
      throw _PermanentFailure('invalid address in queued message: $text');
    }
    return parsed.single;
  }
}
