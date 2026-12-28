// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:typed_data';

import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_sort/mail_sort.dart';
import 'package:mail_store/mail_store.dart';

import 'account_synchronizer.dart';
import 'app_data/app_data_sync.dart';
import 'connection_budget.dart';
import 'connector.dart';
import 'folder_rules.dart';
import 'idle_watcher.dart';
import 'mail_vectors.dart';
import 'mailbox_synchronizer.dart';
import 'message_loader.dart';
import 'on_demand_connections.dart';
import 'outbox_replayer.dart';
import 'screener_archiver.dart';
import 'sender_blocker.dart';
import 'server_rules.dart';
import 'server_search.dart';
import 'sieve_script_lock.dart';
import 'summary_mapper.dart';
import 'sync_connections.dart';
import 'text_prefetch.dart';
import 'vacation_responder.dart';

/// A message the SMTP server took: its Outbox entry (gone by now, or kept
/// until its copy is in Sent), told apart from a later one with that id.
typedef AcceptedSend = ({int id, DateTime createdAt});

/// Something the UI may want to show.
sealed class SyncEvent {
  const SyncEvent(this.accountId, {this.accepted = const {}});

  final AccountId accountId;

  /// The messages the SMTP server took since the account's last event.
  final Set<AcceptedSend> accepted;
}

final class AccountSyncStarted extends SyncEvent {
  const AccountSyncStarted(super.accountId);
}

final class AccountSynced extends SyncEvent {
  const AccountSynced(super.accountId, this.report, {super.accepted});

  final AccountSyncReport report;
}

final class AccountSyncFailed extends SyncEvent {
  const AccountSyncFailed(super.accountId, this.failure, {super.accepted});

  final SyncFailure failure;
}

/// Runs syncs for all accounts: on demand, when IDLE reports a change,
/// and periodically. Syncs of one account never overlap.
///
/// Every IMAP connection it opens counts in one [ConnectionBudget] per
/// account (4 by default, IDLE included), shared by the syncs, the
/// on-demand work and IDLE; see docs/architecture.md, "Connections".
///
/// With `serverRules: false`, syncs leave the server's copy of the rules
/// ([ServerRules]) alone: for engines in an isolate other than the app's,
/// out of reach of its [SieveScriptLock].
final class SyncEngine {
  SyncEngine(
    this._store,
    this._connector, {
    MessageClassifier? classifier,
    SyncSettings settings = const SyncSettings(),
    this.fullSyncInterval = const Duration(minutes: 5),
    this.inboxCheckInterval,
    this.changeDelay = const Duration(milliseconds: 500),
    SyncCodeProvider? syncCodes,
    ConnectionBudget? connections,
    List<Duration> refusalRetryDelays = const [
      Duration(seconds: 2),
      Duration(seconds: 5),
    ],
    Backoff? backoff,
    this.vectors,
    bool serverRules = true,
  }) : connections = connections ?? ConnectionBudget(_connector),
       _backoff = backoff ?? Backoff(),
       appData = syncCodes == null ? null : AppDataSync(_store, syncCodes),
       _mailboxSync = MailboxSynchronizer(
         _store,
         // By default the header rules, plus what each sender's other
         // mail shows (on the device; see LearnedClassifier).
         SummaryMapper(
           classifier ??
               LearnedClassifier(
                 const HeaderRuleClassifier(),
                 StoreSenderHistory(_store),
               ),
         ),
         settings: settings,
         vectors: vectors,
       ),
       _loader = MessageLoader(_store, vectors: vectors),
       _files = FileLookup(_store) {
    _prefetch = TextPrefetch(_store, vectors: vectors, loader: _loader);
    _onDemand = OnDemandConnections(
      _connector,
      budget: this.connections,
      retryDelays: refusalRetryDelays,
    );
    _background = OnDemandConnections(
      _connector,
      budget: this.connections,
      priority: ConnectionPriority.background,
      retryDelays: const [],
    );
    _syncConnections = SyncConnections(_connector, budget: this.connections);
    _synchronizer = AccountSynchronizer(
      _store,
      _connector,
      _mailboxSync,
      _replayer,
      rules: FolderRuleApplier(_store),
      blocker: SenderBlocker(_store),
      screener: ScreenerArchiver(_store),
      appData: appData,
      serverRules: serverRules
          ? ServerRules(_store, _connector.sieve, lock: _sieveLock)
          : null,
      connections: _syncConnections,
    );
  }

  final MailStore _store;
  final MailConnector _connector;

  /// The server rules' changes to each account's Sieve script and the
  /// user's ([vacation]) take turns.
  final _sieveLock = SieveScriptLock();

  /// The out-of-office reply, written in turn with the server rules.
  late final vacation = VacationResponder(_connector.sieve, lock: _sieveLock);

  /// Every connection of an account counts here: the syncs', the
  /// on-demand ones and IDLE.
  final ConnectionBudget connections;

  /// After a login refused for being one connection too many, an
  /// account's periodic syncs and inbox checks wait this long (longer
  /// after each refusal in a row).
  final Backoff _backoff;
  final _refusals = <AccountId, ({int count, DateTime until})>{};

  /// Accounts whose server refused their password or sign-in (wrong,
  /// changed or revoked), which retrying cannot fix: no periodic sync,
  /// inbox check or IDLE logs in again (providers lock an account after
  /// repeated failed logins) until a sync asked for directly works
  /// ([syncAccount]) or the account changes ([accountChanged]).
  final Set<AccountId> _signInRefused = {};

  /// App data sync between the user's devices; null without a code source.
  final AppDataSync? appData;

  /// Makes each email's vector as it is stored (and again when its body
  /// arrives); null to make none here (the Android background checks).
  final MailVectors? vectors;
  final MailboxSynchronizer _mailboxSync;
  final MessageLoader _loader;
  final FileLookup _files;

  /// "Available offline": the text of recent mail, ahead of time.
  late final TextPrefetch _prefetch;

  /// Emails the prefetch could not download in this engine's life (gone
  /// from the server, a folder reset): not tried again until it starts
  /// again; the syncs meanwhile tidy up what is gone.
  final Set<MessageId> _prefetchSkipped = {};
  late final OnDemandConnections _onDemand;

  /// A second on-demand connection per account for work nobody waits on
  /// (reading receipts ahead of time), so a message the user opens never
  /// queues behind it.
  late final OnDemandConnections _background;

  /// Connections kept between syncs, so the frequent inbox check does
  /// not log in every time.
  late final SyncConnections _syncConnections;
  late final AccountSynchronizer _synchronizer;

  /// The outbox's replays: the syncs' and the user's ([replayNow]), one
  /// at a time per account.
  late final OutboxReplayer _replayer = OutboxReplayer(_store)
    ..onAccepted = (entry) => (_accepted[entry.accountId] ??= {}).add((
      id: entry.id,
      createdAt: entry.createdAt,
    ));

  /// The user's replays under way ([replayNow]).
  final Set<Future<void>> _replaying = {};

  /// How often every folder is synced while running.
  final Duration fullSyncInterval;

  /// How often each inbox is checked while running, besides IDLE; null
  /// for none. IDLE delivers new mail at once, but a connection can die
  /// without notice (a phone network drops it, the device slept), and a
  /// sign-in code should never wait for the next full sync.
  final Duration? inboxCheckInterval;

  /// Changes arriving close together are handled in one sync.
  final Duration changeDelay;

  // Delivered when they happen, so an event is always seen before the call
  // that caused it returns (the sync worker relies on this order).
  final _events = StreamController<SyncEvent>.broadcast(sync: true);
  final Map<AccountId, _AccountSyncs> _syncs = {};
  final Map<AccountId, _PendingRequest> _pendingRequests = {};
  bool _stopping = false;
  bool _disposed = false;
  final List<Timer> _scheduled = [];
  final Set<Future<void>> _watching = {};
  Completer<void>? _stop;
  Completer<void>? _stopWatching;
  Timer? _periodic;
  Timer? _inboxChecks;

  Stream<SyncEvent> get events => _events.stream;

  bool get isRunning => _stop != null;

  /// Syncs one account now, or after the sync already running for it.
  /// Failures are reported as [AccountSyncFailed] events, not thrown.
  ///
  /// An account has at most one sync running and one waiting: what is
  /// asked for while one waits joins it (its folders added; a full sync
  /// covers every folder, and views like Gmail's Starred asked for are
  /// added), and every caller gets that sync's report. Different accounts
  /// sync side by side. While the engine stops, nothing new starts (null).
  ///
  /// Asked for directly, it also tries an account whose sign-in was
  /// refused, and once that works its background syncs start again.
  Future<AccountSyncReport?> syncAccount(
    AccountId accountId, {
    Set<MailboxId>? mailboxIds,
  }) => _sync(accountId, _SyncRequest(mailboxIds));

  Future<AccountSyncReport?> _sync(AccountId accountId, _SyncRequest request) {
    if (_stopping || _disposed) return Future.value();
    final syncs = _syncs.putIfAbsent(accountId, _AccountSyncs.new);
    if (syncs.waiting case final waiting?) {
      waiting.request = waiting.request.join(request);
      return waiting.done.future;
    }
    final sync = _WaitingSync(request);
    if (syncs.done != null) {
      syncs.waiting = sync;
    } else {
      syncs.done = _runSyncs(accountId, syncs, sync);
    }
    return sync.done.future;
  }

  /// Runs [first], then the sync that waited meanwhile, one at a time.
  Future<void> _runSyncs(
    AccountId accountId,
    _AccountSyncs syncs,
    _WaitingSync first,
  ) async {
    // Runs after the caller noted that this account has a sync running.
    await null;
    _WaitingSync? next = first;
    while (next != null) {
      next.done.complete(await _syncOnce(accountId, next.request));
      next = syncs.waiting;
      syncs.waiting = null;
      if (next != null && (_stopping || _disposed)) {
        next.done.complete(null);
        next = null;
      }
    }
    _syncs.remove(accountId);
  }

  /// One sync of [accountId]; never throws.
  Future<AccountSyncReport?> _syncOnce(
    AccountId accountId,
    _SyncRequest request,
  ) async {
    // Asked for before the account's sign-in was refused.
    if (request.background && _signInRefused.contains(accountId)) return null;
    try {
      final account = _store.accounts.byId(accountId);
      // Came from another device: waits for the user to sign in here.
      if (account == null || account.needsSignIn) return null;
      _emit(AccountSyncStarted(accountId));
      final report = await _synchronizer.sync(
        account,
        mailboxIds: request.full ? null : request.mailboxIds,
        alsoMailboxIds: request.full ? request.mailboxIds : const {},
      );
      _refusals.remove(accountId);
      _signInRefused.remove(accountId);
      _emit(
        AccountSynced(accountId, report, accepted: _takeAccepted(accountId)),
      );
      return report;
    } on Object catch (e) {
      if (e is ImapAuthenticationException && e.temporary) {
        final count = (_refusals[accountId]?.count ?? 0) + 1;
        _refusals[accountId] = (
          count: count,
          until: DateTime.now().add(_backoff.after(count - 1)),
        );
      }
      _failed(accountId, SyncFailure.from(e));
      return null;
    }
  }

  /// Reports [failure]; a refused sign-in also stops [accountId]'s
  /// background logins ([_signInRefused]).
  void _failed(AccountId accountId, SyncFailure failure) {
    if (failure.kind == SyncFailureKind.authentication) {
      _signInRefused.add(accountId);
    }
    _emit(
      AccountSyncFailed(accountId, failure, accepted: _takeAccepted(accountId)),
    );
  }

  /// Sends accepted but not yet told in an event.
  final _accepted = <AccountId, Set<AcceptedSend>>{};

  Set<AcceptedSend> _takeAccepted(AccountId accountId) =>
      _accepted.remove(accountId) ?? const {};

  void _emit(SyncEvent event) {
    if (!_events.isClosed) _events.add(event);
  }

  /// Asks for a sync soon (e.g. after the user acted on mail). Requests
  /// arriving within [changeDelay] of the first are merged into one.
  ///
  /// With [replay] (the user just changed something), the queued changes
  /// go to the server first as the user's work ([replayNow]), without
  /// waiting for a sync under way.
  void requestSync(
    AccountId accountId, {
    Set<MailboxId>? mailboxIds,
    bool replay = false,
  }) => _request(accountId, _SyncRequest(mailboxIds), replay: replay);

  void _request(
    AccountId accountId,
    _SyncRequest request, {
    bool replay = false,
  }) {
    if (_pendingRequests[accountId] case final pending?) {
      pending.request = pending.request.join(request);
      pending.replay |= replay;
      return;
    }
    final pending = _PendingRequest(request)..replay = replay;
    pending.timer = Timer(changeDelay, () {
      if (_pendingRequests[accountId] == pending) {
        _pendingRequests.remove(accountId);
      }
      unawaited(() async {
        if (pending.replay) await replayNow(accountId);
        await _sync(accountId, pending.request);
      }());
    });
    _pendingRequests[accountId] = pending;
  }

  /// Replays what is due in [accountId]'s outbox now, as the user's work,
  /// outside the account's syncs (it waits neither for the one running
  /// nor for the one waiting): a message whose undo delay is over goes to
  /// the SMTP server at once, on its own connection, and its copy in
  /// Sent, its \Answered flag and the old draft's removal follow on an
  /// IMAP connection taken with [ConnectionPriority.send], ahead of
  /// everything else; the user's other changes with
  /// [ConnectionPriority.user]. A sync's replay under way stops before
  /// its next entry and leaves the rest to this one, so nothing is
  /// replayed twice ([OutboxReplayer]).
  ///
  /// Never throws: what fails is retried by the sync that follows, which
  /// reports it.
  Future<void> replayNow(AccountId accountId) async {
    if (_stopping || _disposed) return;
    final account = _store.accounts.byId(accountId);
    if (account == null) return;
    final done = () async {
      try {
        await _replayer.replayForUser(
          account,
          smtp: () => _connector.smtp(account),
          withImap: (replay) {
            final sending = _store.outbox
                .due(accountId)
                .any((e) => e.action is SendAction);
            return _onDemand.run(
              account,
              replay,
              priority: sending
                  ? ConnectionPriority.send
                  : ConnectionPriority.user,
            );
          },
          othersWait: () => connections.contended(accountId),
        );
      } on Object {
        // Retried by the sync that follows.
      }
    }();
    _replaying.add(done);
    try {
      await done;
    } finally {
      _replaying.remove(done);
    }
  }

  /// Starts syncing every account, watching each inbox with IDLE.
  void start() {
    if (_stop != null) return;
    _stop = Completer<void>();
    _watch();
    _periodic = Timer.periodic(fullSyncInterval, (_) {
      for (final account in _accounts()) {
        if (!_backingOff(account.id)) {
          unawaited(_sync(account.id, _SyncRequest.background(null)));
        }
      }
    });
    if (inboxCheckInterval case final interval?) {
      _inboxChecks = Timer.periodic(interval, (_) => checkInboxes());
    }
    _syncWhenDue();
  }

  /// A sync of every account, then IDLE on each inbox until [stop] or
  /// [reconnect].
  void _watch() {
    final stop = _stopWatching = Completer<void>();
    for (final account in _accounts()) {
      final running = _runAccount(account, stop.future);
      _watching.add(running);
      unawaited(running.whenComplete(() => _watching.remove(running)));
    }
  }

  /// Whether [accountId]'s server refused a login for having too many
  /// connections a short while ago, or refused its sign-in: background
  /// syncs wait then.
  bool _backingOff(AccountId accountId) {
    if (_signInRefused.contains(accountId)) return true;
    final refusals = _refusals[accountId];
    return refusals != null && DateTime.now().isBefore(refusals.until);
  }

  /// A quick look at every inbox for new mail.
  void checkInboxes() {
    for (final account in _accounts()) {
      if (_backingOff(account.id)) continue;
      final inbox = _inboxOf(account.id);
      if (inbox != null) {
        _request(account.id, _SyncRequest.background({inbox.id}));
      }
    }
  }

  /// The accounts, or none when the store cannot be read just now (it is
  /// read again next time). Timers and IDLE call this: an error thrown
  /// there would end the sync worker.
  List<Account> _accounts() {
    try {
      return [
        for (final a in _store.accounts.all())
          if (!a.needsSignIn) a,
      ];
    } on Object {
      return const [];
    }
  }

  StoredMailbox? _inboxOf(AccountId accountId) {
    try {
      return _store.mailboxes.inbox(accountId);
    } on Object {
      return null;
    }
  }

  /// Syncs every account now and opens fresh IDLE connections, for when
  /// the app comes back after a while: the old connections may have died
  /// silently while it was in the background. Nothing while not running.
  void reconnect() {
    if (_stop == null) return;
    final old = _stopWatching;
    if (old != null && !old.isCompleted) old.complete();
    unawaited(_syncConnections.closeAll());
    _watch();
  }

  /// A sync when each queued change waiting for its time becomes due
  /// (messages scheduled with "Send later", sends in their undo delay),
  /// so they go out on time after the app starts again. The periodic
  /// sync catches them too, a little later, if a timer does not fire
  /// (for example while the device sleeps).
  void _syncWhenDue() {
    final now = DateTime.now();
    for (final account in _store.accounts.all()) {
      final times = {
        for (final entry in _store.outbox.all(account.id))
          if (entry.state == OutboxState.pending &&
              entry.notBefore.isAfter(now))
            entry.notBefore,
      };
      for (final at in times) {
        syncAt(account.id, at);
      }
    }
  }

  /// Stops watching and waits for running syncs to finish. Syncs waiting
  /// to run, or asked for meanwhile, are dropped (null).
  Future<void> stop() async {
    _stopping = true;
    _periodic?.cancel();
    _inboxChecks?.cancel();
    _inboxChecks = null;
    final watching = _stopWatching;
    _stopWatching = null;
    if (watching != null && !watching.isCompleted) watching.complete();
    for (final pending in _pendingRequests.values) {
      pending.timer.cancel();
    }
    _pendingRequests.clear();
    for (final timer in _scheduled) {
      timer.cancel();
    }
    _scheduled.clear();
    final stop = _stop;
    _stop = null;
    if (stop != null && !stop.isCompleted) stop.complete();
    // Syncs waiting for a connection give up rather than start now.
    connections.cancelWaits();
    for (final syncs in _syncs.values) {
      syncs.waiting?.done.complete(null);
      syncs.waiting = null;
    }
    try {
      await Future.wait([
        for (final syncs in [..._syncs.values]) ?syncs.done,
        ..._replaying,
      ]);
      // IDLE connections are closed when their watchers end.
      await Future.wait([..._watching]);
      await _syncConnections.closeAll();
    } finally {
      _stopping = false;
    }
  }

  /// Embeds stored emails that have no vector yet (see [VectorBackfill]):
  /// as fast as [policy] allows, until it says stop, [stopped] is true or
  /// [max] are done; with [since], only mail received since then. Null
  /// without [vectors].
  Future<BackfillResult?> backfillVectors({
    required BackfillPolicy policy,
    bool Function()? stopped,
    int? max,
    DateTime? since,
  }) async {
    final v = vectors;
    if (v == null || _disposed) return null;
    return VectorBackfill(_store, v).run(
      policy: policy,
      stopped: () => _disposed || (stopped?.call() ?? false),
      max: max,
      since: since,
    );
  }

  /// "Available offline" ([TextPrefetch]): downloads the text, never the
  /// attachments, of the mail received since [since] (all with null)
  /// that has no body stored, newest first, [batch] emails at a time per
  /// account in turn, until none is left, [max] are done, [stopped] is
  /// true or [policy] (asked before each round) says stop.
  ///
  /// It is background work: each batch takes its own connection from the
  /// account's budget at [ConnectionPriority.background] and gives it
  /// back, stops before the next email once anything else waits for one
  /// of the account's connections (the user's work and syncs go first),
  /// and pauses [policy]'s pace (or [pause]) between rounds. An account
  /// whose server can't be reached is left for the next run, and so is
  /// one with more than [MailboxSynchronizer.maxUnreadable] emails in a
  /// run whose answer can't be read (each is left out from then on).
  /// Resumable:
  /// what is stored stays, and the next run starts with the newest email
  /// still without its text.
  Future<PrefetchResult> prefetchText({
    DateTime? since,
    int? max,
    int batch = 10,
    Duration pause = const Duration(milliseconds: 200),
    bool Function()? stopped,
    BackfillPolicy? policy,
  }) async {
    bool halt() => _disposed || (stopped?.call() ?? false);
    var fetched = 0;
    var early = false;
    final trouble = _PrefetchTrouble();
    final accounts = _store.accounts.all();
    outer:
    while (true) {
      if (halt()) {
        early = true;
        break;
      }
      var wait = pause;
      if (policy != null) {
        final pace = await policy();
        if (pace == null || halt()) {
          early = true;
          break;
        }
        wait = pace > pause ? pace : pause;
      }
      var progressed = false;
      for (final account in accounts) {
        if (halt()) {
          early = true;
          break outer;
        }
        if (trouble.unreachable.contains(account.id)) continue;
        final room = max == null ? batch : (max - fetched).clamp(0, batch);
        if (room == 0) break outer;
        final next = _prefetch.next(
          account.id,
          since: since,
          limit: trouble.takeLimit(account.id, room),
          skip: _prefetchSkipped,
        );
        if (next.isEmpty) continue;
        final stored = <MessageId>{};
        try {
          await _background.run(
            account,
            (imap) => _prefetch.fetch(
              imap,
              next,
              stop: () => halt() || connections.contended(account.id),
              stored: stored,
              skipped: _prefetchSkipped,
            ),
          );
          progressed = true;
        } on MailProtocolException {
          trouble.badAnswer(account.id, next, _prefetchSkipped);
          progressed = true;
        } on Object {
          // Offline, signed out or refused: the next run tries again.
          trouble.unreachable.add(account.id);
        }
        fetched += stored.length;
        if (wait > Duration.zero) await Future<void>.delayed(wait);
      }
      if (!progressed) break;
    }
    return PrefetchResult(
      fetched: fetched,
      left: _leftToPrefetch(accounts, since),
      stoppedEarly: early,
      unreachable: trouble.unreachable.length,
    );
  }

  int _leftToPrefetch(List<Account> accounts, DateTime? since) {
    var left = 0;
    for (final account in accounts) {
      left += _prefetch.left(account.id, since: since);
    }
    return left;
  }

  Future<void> dispose() async {
    _disposed = true;
    vectors?.model.drop();
    await stop();
    await _onDemand.closeAll();
    await _background.closeAll();
    await connections.close();
    await _events.close();
  }

  /// [messageId]'s body, downloaded now if it is not stored yet. Throws
  /// [BodyUnavailableException], or a [MailException] when the server
  /// cannot be reached.
  ///
  /// By default the user opens it: the whole message (`BODY.PEEK[]`,
  /// attachments included), also when only its text is stored, on a
  /// connection taken with [ConnectionPriority.open].
  ///
  /// With [textOnly], for what nobody opened (the Found pages' "Read
  /// emails", the AI features), and always with [background] (reading
  /// ahead, nobody waiting): any body stored, else its text alone
  /// ([MessageLoader.loadText]: never an attachment). [background]
  /// downloads use their own connection at
  /// [ConnectionPriority.background], so they never hold up one the user
  /// opened; the others take one at [ConnectionPriority.user].
  Future<Uint8List> loadBody(
    MessageId messageId, {
    bool background = false,
    bool textOnly = false,
  }) async {
    final text = textOnly || background;
    final cached = text
        ? _store.messages.body(messageId)
        : _store.messages.fullBody(messageId);
    if (cached != null) {
      _loader.findCode(messageId, cached);
      return cached;
    }
    final account = _accountOfMessage(messageId);
    try {
      Future<Uint8List> load(ImapClient imap) => text
          ? _loader.loadText(imap, messageId)
          : _loader.load(imap, messageId);
      return await (background
          ? _background.run(account, load)
          : _onDemand.run(
              account,
              load,
              priority: text
                  ? ConnectionPriority.user
                  : ConnectionPriority.open,
            ));
    } on BodyUnavailableException catch (e) {
      // The cache is out of date: let a sync catch up.
      if (e.problem != BodyProblem.tooLarge) requestSync(account.id);
      rethrow;
    }
  }

  /// Looks up which files [messageIds] have (names, types and sizes from
  /// the server's BODYSTRUCTURE; nothing is downloaded or marked read),
  /// for mail synced before the app kept that. Throws a [MailException]
  /// when a server cannot be reached.
  Future<void> lookUpFiles(List<MessageId> messageIds) async {
    final byAccount = <AccountId, List<MessageId>>{};
    for (final id in messageIds) {
      if (_store.messages.byId(id) case final m?) {
        byAccount.putIfAbsent(m.accountId, () => []).add(id);
      }
    }
    for (final MapEntry(key: accountId, value: ids) in byAccount.entries) {
      final account = _store.accounts.byId(accountId);
      if (account == null) continue;
      await _onDemand.run(
        account,
        (imap) => _files.lookUp(imap, ids),
        priority: ConnectionPriority.open,
      );
    }
  }

  /// Downloads up to [count] messages older than the oldest stored one in
  /// [mailboxId] ("load older mail"). Returns how many were added.
  Future<int> fetchOlder(MailboxId mailboxId, {int count = 100}) async {
    final mailbox = _store.mailboxes.byId(mailboxId);
    if (mailbox == null) return 0;
    final account = _store.accounts.byId(mailbox.accountId);
    if (account == null) return 0;
    return _onDemand.run(
      account,
      (imap) => _mailboxSync.fetchOlder(imap, mailbox, count: count),
    );
  }

  /// Searches all of [accountId]'s mail on its server for [text] and
  /// [filters], and stores the summaries of what it finds
  /// ([ServerSearch]). Returns the stored messages found, newest first,
  /// at most [ServerSearch.maxResults]. Throws a [MailException] when the
  /// server cannot be reached.
  Future<List<MessageId>> searchServer(
    AccountId accountId,
    String text, {
    SearchFilters filters = const SearchFilters.none(),
  }) async {
    final account = _store.accounts.byId(accountId);
    if (account == null) return const [];
    return _onDemand.run(
      account,
      (imap) => ServerSearch(
        _store,
        _mailboxSync,
      ).search(imap, account, text, filters: filters),
    );
  }

  /// Replays [accountId]'s outbox at [at] (when a send or another change
  /// comes out of its undo delay, or a "Send later" message is due), as
  /// the user's work ([replayNow]), then syncs it: the message goes out
  /// then rather than at the next periodic sync, and without waiting for
  /// a sync under way. Only [mailboxIds] sync when given (the folders
  /// the change touched), else every folder.
  void syncAt(AccountId accountId, DateTime at, {Set<MailboxId>? mailboxIds}) {
    final delay = at.difference(DateTime.now());
    _scheduled.add(
      Timer(delay.isNegative ? Duration.zero : delay, () {
        if (_stop == null) return;
        unawaited(() async {
          await replayNow(accountId);
          await syncAccount(accountId, mailboxIds: mailboxIds);
        }());
      }),
    );
    _scheduled.removeWhere((t) => !t.isActive);
  }

  /// Creates the folder [name] on the server ("Projects/2026" makes a
  /// subfolder) and returns its id. A folder that already exists counts
  /// as created. Throws [ArgumentError] for an unusable name, or a
  /// [MailException] when the server cannot be reached.
  Future<MailboxId> createFolder(AccountId accountId, String name) async {
    final account = _store.accounts.byId(accountId);
    if (account == null) throw ArgumentError.value(accountId, 'accountId');
    final encoded = FolderNames.newFolder(
      _store.mailboxes.forAccount(accountId),
      name,
    );
    return _onDemand.run(account, (imap) async {
      await imap.create(encoded); // an existing folder counts as created
      _store.mailboxes.replaceAll(accountId, await imap.listMailboxes());
      return _store.mailboxes
          .forAccount(accountId)
          .firstWhere(
            (m) => m.encodedName == encoded,
            orElse: () =>
                throw StateError('the server did not list the new folder'),
          )
          .id;
    });
  }

  /// Removes this device's sync data from the sync account's folder and
  /// forgets the merged state (sync was turned off on this device).
  Future<void> forgetAppData() async {
    final sync = appData;
    final account = sync?.account;
    if (sync == null || account == null) return;
    await _onDemand.run(account, (imap) => sync.forget(imap, account));
  }

  /// Closes the connections of an account (after it was removed or its
  /// settings changed): kept ones now, those in use when they are done.
  Future<void> accountChanged(AccountId accountId) async {
    await _onDemand.close(accountId);
    await _background.close(accountId);
    await _syncConnections.close(accountId);
    await connections.forget(accountId);
    _refusals.remove(accountId);
    _signInRefused.remove(accountId);
  }

  /// After accounts were added, removed or changed: [accountChanged] for
  /// each, also those no longer there.
  Future<void> accountsChanged() async {
    final ids = {
      for (final account in _store.accounts.all()) account.id,
      ...connections.accountIds,
    };
    for (final id in ids) {
      await accountChanged(id);
    }
  }

  Account _accountOfMessage(MessageId messageId) {
    final message = _store.messages.byId(messageId);
    final account = message == null
        ? null
        : _store.accounts.byId(message.accountId);
    if (account == null) {
      throw const BodyUnavailableException(BodyProblem.gone);
    }
    return account;
  }

  /// A sync of [account], then IDLE on its inbox until [stop]; neither
  /// while its sign-in is refused, so it does not log in again.
  Future<void> _runAccount(Account account, Future<void> stop) async {
    if (_signInRefused.contains(account.id)) return;
    await _sync(account.id, _SyncRequest.background(null));
    if (_signInRefused.contains(account.id)) return;
    final inbox = _inboxOf(account.id);
    if (inbox == null) return;
    await IdleWatcher(_connector, budget: connections).watch(
      account,
      inbox,
      stop: stop,
      onChange: () => _request(account.id, _SyncRequest.background({inbox.id})),
      // It may end after dispose closed the events: _failed drops it then.
      onFailure: (failure) => _failed(account.id, failure),
    );
  }
}

// The accounts a prefetch run had trouble with.
final class _PrefetchTrouble {
  /// Left for the next run.
  final Set<AccountId> unreachable = {};

  /// Batches with an answer that couldn't be read.
  final Map<AccountId, int> _unreadable = {};

  /// Emails to ask for one at a time, after a batch with an odd one.
  final Map<AccountId, int> _alone = {};

  /// How many emails to ask [id] for next, at most [room].
  int takeLimit(AccountId id, int room) {
    final single = _alone[id] ?? 0;
    if (single == 0) return room;
    _alone[id] = single - 1;
    return 1;
  }

  /// [batch] got an answer that couldn't be read; [skipped] holds the
  /// emails left out.
  void badAnswer(
    AccountId id,
    List<StoredMessage> batch,
    Set<MessageId> skipped,
  ) {
    if (batch.any((m) => skipped.contains(m.id))) {
      final odd = _unreadable.update(id, (n) => n + 1, ifAbsent: () => 1);
      if (odd > MailboxSynchronizer.maxUnreadable) unreachable.add(id);
    } else if (batch.length > 1) {
      _alone[id] = batch.length;
    } else {
      // Not about an email: the server can't be talked to.
      unreachable.add(id);
    }
  }
}

/// What a sync covers: every folder ([full], plus [mailboxIds] that a full
/// sync leaves out, such as Gmail's Starred), or only [mailboxIds].
final class _SyncRequest {
  _SyncRequest(Set<MailboxId>? mailboxIds) : this._of(mailboxIds, false);

  /// One nobody asked for (periodic, an inbox check, IDLE): dropped when
  /// it comes to run while the account's sign-in is refused.
  _SyncRequest.background(Set<MailboxId>? mailboxIds)
    : this._of(mailboxIds, true);

  _SyncRequest._of(Set<MailboxId>? mailboxIds, this.background)
    : full = mailboxIds == null,
      mailboxIds = {...?mailboxIds};

  _SyncRequest._(this.full, this.mailboxIds, this.background);

  final bool full;
  final Set<MailboxId> mailboxIds;
  final bool background;

  /// One sync that covers both; asked for if either was.
  _SyncRequest join(_SyncRequest other) => _SyncRequest._(full || other.full, {
    ...mailboxIds,
    ...other.mailboxIds,
  }, background && other.background);
}

/// An account's syncs: the one running (until [done]) and the next.
final class _AccountSyncs {
  Future<void>? done;
  _WaitingSync? waiting;
}

final class _WaitingSync {
  _WaitingSync(this.request);

  _SyncRequest request;
  final done = Completer<AccountSyncReport?>();
}

/// A [SyncEngine.requestSync] waiting for its delay.
final class _PendingRequest {
  _PendingRequest(this.request);

  _SyncRequest request;

  /// Whether the queued changes go to the server first, as the user's.
  bool replay = false;
  late final Timer timer;
}
