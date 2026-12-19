// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:isolate';

import 'package:mail_embed/mail_embed.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_sort/mail_sort.dart';
import 'package:mail_store/mail_store.dart';

import 'account_synchronizer.dart';
import 'app_data/app_data_sync.dart';
import 'connector.dart';
import 'mail_vectors.dart';
import 'message_loader.dart';
import 'sync_engine.dart';
import 'text_prefetch.dart';
import 'vacation_responder.dart';

/// Builds the connector inside the worker. Must be a top-level or static
/// function, or a closure over plain data, so it can be sent to it.
typedef ConnectorFactory = MailConnector Function(
  CredentialProvider credentials,
);

MailConnector _defaultConnector(CredentialProvider credentials) =>
    DefaultMailConnector(credentials);

/// What the worker needs to start.
final class SyncWorkerConfig {
  const SyncWorkerConfig({
    required this.databasePath,
    required this.key,
    this.connector = _defaultConnector,
    this.fullSyncInterval = const Duration(minutes: 5),
    this.inboxCheckInterval = const Duration(minutes: 1),
    this.embeddingModel,
  });

  final String databasePath;
  final DatabaseKey key;
  final ConnectorFactory connector;
  final Duration fullSyncInterval;

  /// Reads the embedding model's bytes inside the worker, when there is
  /// mail to embed (never before); null to make no vectors.
  final EmbeddingBytes? embeddingModel;

  /// How often inboxes are checked besides IDLE, while the app runs.
  final Duration? inboxCheckInterval;
}

/// A request the worker could not complete.
final class SyncWorkerException implements Exception {
  const SyncWorkerException(this.failure);

  final SyncFailure failure;

  @override
  String toString() =>
      'SyncWorkerException(${failure.kind.name}: ${failure.message})';
}

/// Runs the [SyncEngine] in a background isolate, so syncing never makes
/// the UI stutter. The worker opens its own connection to the encrypted
/// database; the UI reads what it writes.
///
/// Passwords stay with the caller: the worker asks for one through
/// [CredentialProvider] each time it logs in, so the keychain is only
/// used from the UI isolate.
final class SyncWorker {
  SyncWorker._(this._config, this._credentials, this._syncCodes);

  /// Starts the worker. [syncCodes] gives the app data sync code (null
  /// when sync is off); it is asked each time it is needed and never kept
  /// in the worker.
  static Future<SyncWorker> spawn(
    SyncWorkerConfig config, {
    required CredentialProvider credentials,
    SyncCodeProvider? syncCodes,
  }) async {
    final worker = SyncWorker._(config, credentials, syncCodes);
    await worker._spawn();
    return worker;
  }

  final SyncWorkerConfig _config;
  final CredentialProvider _credentials;
  final SyncCodeProvider? _syncCodes;
  // Delivered as they arrive, so an event always reaches listeners before
  // the reply to the request that caused it.
  final _events = StreamController<SyncEvent>.broadcast(sync: true);
  final _pending = <int, Completer<Object?>>{};
  final _restarts = <DateTime>[];
  int _nextId = 0;
  bool _started = false;
  bool _closed = false;

  Isolate? _isolate;
  SendPort? _commands;
  ReceivePort? _inbox;
  Future<void>? _respawning;

  /// Sync progress and failures, as from [SyncEngine.events].
  Stream<SyncEvent> get events => _events.stream;

  /// Starts syncing every account (and watching their inboxes).
  Future<void> start() async {
    _started = true;
    await _request(const _Start());
  }

  /// Stops syncing; waits for running syncs to finish.
  Future<void> stop() async {
    _started = false;
    await _request(const _Stop());
  }

  /// Syncs one account now, or all.
  Future<void> syncNow([AccountId? accountId]) => _request(_SyncNow(accountId));

  /// Syncs one folder now (one not synced in the background, such as
  /// Gmail's Starred, when the user opens it).
  Future<void> syncFolder(MailboxId mailboxId) =>
      _request(_SyncFolder(mailboxId));

  /// Asks for a sync soon (after a local change): the queued changes go
  /// to the server first, then [mailboxIds] sync, or every folder.
  void requestSync(AccountId accountId, {Set<MailboxId>? mailboxIds}) =>
      unawaited(
        _request(_RequestSync(accountId, mailboxIds))
            .catchError((Object _) => null),
      );

  /// A quick look at every inbox for new mail.
  void checkInboxes() =>
      unawaited(_request(const _CheckInboxes()).catchError((Object _) => null));

  /// The app is back after a while: syncs now and opens fresh IDLE
  /// connections (the old ones may have died in the background).
  void reconnect() =>
      unawaited(_request(const _Reconnect()).catchError((Object _) => null));

  /// Syncs the account at [at] (a delayed send becomes due then): the
  /// queued changes go to the server first, then [mailboxIds] sync, or
  /// every folder.
  void syncAt(AccountId accountId, DateTime at, {Set<MailboxId>? mailboxIds}) =>
      unawaited(
        _request(_SyncAt(accountId, at, mailboxIds))
            .catchError((Object _) => null),
      );

  /// [requestSync] for each account's folders in [folders].
  void requestFolderSync(Map<AccountId, Set<MailboxId>> folders) => folders
      .forEach((id, mailboxIds) => requestSync(id, mailboxIds: mailboxIds));

  /// [syncAt] for each account's folders in [folders].
  void syncFoldersAt(Map<AccountId, Set<MailboxId>> folders, DateTime at) =>
      folders.forEach(
        (id, mailboxIds) => syncAt(id, at, mailboxIds: mailboxIds),
      );

  /// Downloads the whole message the user opens into the store (with its
  /// attachments). Throws [BodyUnavailableException] or
  /// [SyncWorkerException].
  Future<void> loadBody(MessageId messageId) => _request(_LoadBody(messageId));

  /// Downloads the text of a message nobody is waiting for (reading
  /// receipts ahead of time), never its attachments, on its own
  /// connection: messages the user opens never wait behind it.
  Future<void> loadBodyInBackground(MessageId messageId) =>
      _request(_LoadBody(messageId, background: true));

  /// Downloads the text of a message the user asked to have read but
  /// did not open (the Found pages' "Read emails", the AI features),
  /// never its attachments. Throws [BodyUnavailableException] or
  /// [SyncWorkerException].
  Future<void> loadText(MessageId messageId) =>
      _request(_LoadBody(messageId, textOnly: true));

  /// Looks up which files messages have, without downloading them (see
  /// [SyncEngine.lookUpFiles]). Throws [SyncWorkerException].
  Future<void> lookUpFiles(List<MessageId> messageIds) =>
      _request(_LookUpFiles(List.unmodifiable(messageIds)));

  /// Sorts stored mail again when the sorting rules changed, here in the
  /// worker so the screen never waits for it; returns how many messages
  /// were looked at (0 when nothing was needed). An interrupted run
  /// carries on next time.
  Future<int> resortIfNeeded() async => await _request(const _Resort()) as int;

  /// Counts the search words of mail stored by a version without them
  /// (see [SearchWordsRepository.addPending]), here in the worker so the
  /// screen never waits for it; returns how many messages were counted.
  /// An interrupted run carries on next time.
  Future<int> countSearchWords() async =>
      await _request(const _CountSearchWords()) as int;

  /// Searches all of an account's mail on its server (see
  /// [SyncEngine.searchServer]); returns the ids of the stored messages
  /// found, newest first. Throws [SyncWorkerException] (offline, refused).
  Future<List<MessageId>> searchServer(
    AccountId accountId,
    String text, {
    SearchFilters filters = const SearchFilters.none(),
  }) async =>
      (await _request(_SearchServer(accountId, text, filters)) as List<Object?>)
          .cast<MessageId>();

  /// Embeds stored mail that has no vector yet (see
  /// [SyncEngine.backfillVectors]), here in the worker, as fast as
  /// [policy] allows (it is asked before each page, in the worker); with
  /// [recentOnly], only mail of the last week, at most 500. Returns what
  /// it did (how many were embedded, how many are left), or null without
  /// a model. Resumable: what is done stays done.
  Future<BackfillResult?> backfillVectors({
    required BackfillPolicy policy,
    bool recentOnly = false,
  }) async =>
      await _request(_BackfillVectors(policy, recentOnly: recentOnly))
          as BackfillResult?;

  /// "Available offline" (see [SyncEngine.prefetchText]): downloads the
  /// text of up to [max] emails received since [since] (all with null)
  /// that have none stored, newest first, here in the worker, as
  /// background work. Returns what it did; resumable.
  Future<PrefetchResult> prefetchText({DateTime? since, int? max}) async =>
      await _request(_PrefetchText(since, max)) as PrefetchResult;

  /// "Free up space": removes the text stored ahead of time of the emails
  /// not opened since [keepOpenedSince], here in the worker, in short
  /// steps. With [receivedBefore] (a shorter range), only of the emails
  /// received before it ([MessageRepository.removeTextOnly]). Returns how
  /// many were removed.
  Future<int> freeTextOnly(
    DateTime keepOpenedSince, {
    DateTime? receivedBefore,
  }) async => await _request(
    _FreeTextOnly(keepOpenedSince, receivedBefore: receivedBefore),
  ) as int;

  /// Loads older mail of a folder; returns how many messages were added.
  Future<int> fetchOlder(MailboxId mailboxId, {int count = 100}) async =>
      await _request(_FetchOlder(mailboxId, count)) as int;

  /// Creates a folder on the server; returns its id. Throws
  /// [SyncWorkerException] (offline, refused) or [ArgumentError] (a name
  /// that cannot be a folder).
  Future<MailboxId> createFolder(AccountId accountId, String name) async =>
      await _request(_CreateFolder(accountId, name)) as MailboxId;

  /// After accounts were added, removed or changed.
  Future<void> accountsChanged() => _request(const _AccountsChanged());

  /// Removes this device's app data from the sync folder (sync turned off
  /// here). Throws [SyncWorkerException] when offline.
  Future<void> forgetAppData() => _request(const _ForgetAppData());

  /// The out-of-office reply, read and written here in the worker, so a
  /// write takes turns with the server rules' (see [SyncEngine.vacation]).
  /// Throws [MailException], as [VacationResponder] does.
  late final VacationResponder vacation = _WorkerVacation(this);

  /// Stops the worker for good.
  Future<void> close() async {
    if (_closed) return;
    await _request(const _Shutdown()).catchError((Object _) => null);
    _closed = true;
    _teardown();
    _failPending('closed');
    await _events.close();
  }

  // --------------------------------------------------------------- spawning

  Future<void> _spawn() async {
    final inbox = _inbox = ReceivePort();
    final ready = Completer<SendPort>();
    inbox.listen((message) => _receive(message, ready));
    _isolate = await Isolate.spawn(
      _workerMain,
      _Boot(_config, inbox.sendPort),
      debugName: 'sync worker',
      onExit: inbox.sendPort,
      onError: inbox.sendPort,
      errorsAreFatal: true,
    );
    _commands = await ready.future;
  }

  void _receive(Object? message, Completer<SendPort> ready) {
    switch (message) {
      case _Ready(:final commands):
        if (!ready.isCompleted) ready.complete(commands);
      case _Reply(:final id, :final value):
        _pending.remove(id)?.complete(value);
      case _Failed(:final id, :final error):
        _pending.remove(id)?.completeError(error);
      case _Event(:final event):
        _events.add(event);
      case _PasswordRequest(:final id, :final account):
        unawaited(_answerPassword(id, account));
      case _SyncCodeRequest(:final id):
        unawaited(_answerSyncCode(id));
      case null || List<Object?>():
        // Exit (null) or an uncaught error ([error, stack]) in the worker.
        if (!ready.isCompleted) {
          ready.completeError(
            const SyncWorkerException(
              SyncFailure(
                SyncFailureKind.server,
                'the sync worker could not start',
              ),
            ),
          );
        }
        _workerDied();
    }
  }

  Future<void> _answerPassword(int id, Account account) async {
    try {
      final password = await _credentials.passwordFor(account);
      _commands?.send(_PasswordReply(id, password, null));
    } on Object catch (e) {
      _commands?.send(_PasswordReply(id, null, SyncFailure.from(e)));
    }
  }

  Future<void> _answerSyncCode(int id) async {
    String? code;
    try {
      code = await _syncCodes?.syncCode();
    } on Object {
      code = null; // unreadable keychain: no sync this time
    }
    _commands?.send(_SyncCodeReply(id, code));
  }

  /// The worker stopped unexpectedly: fail what was waiting and start a
  /// new one (at most three times in ten minutes, to avoid a crash loop).
  void _workerDied() {
    if (_closed) return;
    _teardown();
    _failPending('the sync worker stopped');
    final now = DateTime.now();
    _restarts.removeWhere(
      (t) => now.difference(t) > const Duration(minutes: 10),
    );
    if (_restarts.length >= 3) {
      _events.close();
      _closed = true;
      return;
    }
    _restarts.add(now);
    _respawning = _spawn()
        .then((_) async {
          if (_started) await _send(const _Start());
        })
        .catchError((Object _) => _workerDied());
  }

  void _teardown() {
    _inbox?.close();
    _inbox = null;
    _commands = null;
    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
  }

  void _failPending(String reason) {
    final waiting = [..._pending.values];
    _pending.clear();
    for (final completer in waiting) {
      completer.completeError(
        SyncWorkerException(SyncFailure(SyncFailureKind.server, reason)),
      );
    }
  }

  Future<Object?> _request(_Command command) async {
    if (_respawning case final respawning?) {
      await respawning;
      _respawning = null;
    }
    return _send(command);
  }

  Future<Object?> _send(_Command command) {
    final commands = _commands;
    if (_closed || commands == null) {
      return Future.error(
        const SyncWorkerException(
          SyncFailure(SyncFailureKind.server, 'the sync worker is not running'),
        ),
      );
    }
    final id = _nextId++;
    final completer = _pending[id] = Completer<Object?>();
    commands.send(_Request(id, command));
    return completer.future;
  }
}

// ------------------------------------------------------------- the worker

Future<void> _workerMain(_Boot boot) async {
  final commands = ReceivePort();
  final reply = boot.replyTo;
  final credentials = _RemoteCredentials(reply);
  final syncCodes = _RemoteSyncCodes(reply);
  final store = MailStore.open(boot.config.databasePath, boot.config.key);
  final model = boot.config.embeddingModel;
  final engine = SyncEngine(
    store,
    boot.config.connector(credentials),
    fullSyncInterval: boot.config.fullSyncInterval,
    inboxCheckInterval: boot.config.inboxCheckInterval,
    syncCodes: syncCodes,
    // The model is read here, in the worker, and only when there is
    // mail to embed.
    vectors: model == null ? null : MailVectors(store, LazyEmbedder(model)),
  );
  final events = engine.events.listen((e) => reply.send(_Event(e)));
  var running = false;
  var closing = false;

  Future<Object?> handle(_Command command) async {
    switch (command) {
      case _Start():
        running = true;
        engine.start();
      case _Stop():
        running = false;
        await engine.stop();
      case _SyncNow(:final accountId):
        final ids = accountId == null
            ? [for (final a in store.accounts.all()) a.id]
            : [accountId];
        await Future.wait([for (final id in ids) engine.syncAccount(id)]);
      case _SyncFolder(:final mailboxId):
        final mailbox = store.mailboxes.byId(mailboxId);
        if (mailbox != null) {
          await engine.syncAccount(mailbox.accountId, mailboxIds: {mailboxId});
        }
      case _RequestSync(:final accountId, :final mailboxIds):
        // From the screen: the user just changed something.
        engine.requestSync(accountId, mailboxIds: mailboxIds, replay: true);
      case _CheckInboxes():
        engine.checkInboxes();
      case _Reconnect():
        engine.reconnect();
      case _SyncAt(:final accountId, :final at, :final mailboxIds):
        engine.syncAt(accountId, at, mailboxIds: mailboxIds);
      case _LoadBody(:final messageId, :final background, :final textOnly):
        await engine.loadBody(
          messageId,
          background: background,
          textOnly: textOnly,
        );
      case _LookUpFiles(:final messageIds):
        await engine.lookUpFiles(messageIds);
      case _FetchOlder(:final mailboxId, :final count):
        return engine.fetchOlder(mailboxId, count: count);
      case _SearchServer(:final accountId, :final text, :final filters):
        return engine.searchServer(accountId, text, filters: filters);
      case _CreateFolder(:final accountId, :final name):
        return engine.createFolder(accountId, name);
      case _ForgetAppData():
        await engine.forgetAppData();
      case _ReadVacation(:final account):
        return engine.vacation.read(account);
      case _WriteVacation(:final account, :final reply, :final zone):
        await engine.vacation.write(account, reply, zone: zone);
      case _Resort():
        // Batches of 200 with a short gap, so sync work in this isolate
        // gets its turns.
        return Resorter(store, batchSize: 200).resortIfNeeded(
          pause: const Duration(milliseconds: 5),
          stopped: () => closing,
        );
      case _CountSearchWords():
        // Batches of 500 with a short gap, as for re-sorting.
        var counted = 0;
        while (!closing) {
          final added = store.searchWords.addPending(limit: 500);
          if (added == 0) break;
          counted += added;
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        return counted;
      case _BackfillVectors(:final policy, :final recentOnly):
        final result = await engine.backfillVectors(
          policy: policy,
          stopped: () => closing,
          max: recentOnly ? 500 : null,
          since: recentOnly
              ? DateTime.now().toUtc().subtract(const Duration(days: 7))
              : null,
        );
        return result;
      case _PrefetchText(:final since, :final max):
        return engine.prefetchText(
          since: since,
          max: max,
          stopped: () => closing,
        );
      case _FreeTextOnly(:final keepOpenedSince, :final receivedBefore):
        // Steps of 200 with a short gap, as for re-sorting.
        var removed = 0;
        while (!closing) {
          final n = store.messages.removeTextOnly(
            keepOpenedSince: keepOpenedSince,
            receivedBefore: receivedBefore,
          );
          if (n == 0) break;
          removed += n;
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        return removed;
      case _AccountsChanged():
        await engine.accountsChanged();
        if (running) {
          await engine.stop();
          engine.start();
        }
      case _Shutdown():
        break;
    }
    return null;
  }

  reply.send(_Ready(commands.sendPort));
  await for (final message in commands) {
    switch (message) {
      case _PasswordReply():
        credentials.answer(message);
      case _SyncCodeReply():
        syncCodes.answer(message);
      case _Request(:final id, command: _Shutdown()):
        closing = true;
        await events.cancel();
        await engine.dispose();
        store.close();
        reply.send(_Reply(id, null));
        commands.close();
      case _Request(:final id, :final command):
        unawaited(
          handle(command).then(
            (value) => reply.send(_Reply(id, value)),
            onError: (Object e) => reply.send(_Failed(id, _sendable(e))),
          ),
        );
    }
  }
}

/// [SyncWorker.vacation]: the worker's failures become [MailException]s.
final class _WorkerVacation implements VacationResponder {
  _WorkerVacation(this._worker);

  final SyncWorker _worker;

  @override
  Future<VacationState> read(Account account) async =>
      await _ask(_ReadVacation(account)) as VacationState;

  @override
  Future<void> write(
    Account account,
    VacationReply reply, {
    required Duration zone,
  }) => _ask(_WriteVacation(account, reply, zone));

  Future<Object?> _ask(_Command command) async {
    try {
      return await _worker._request(command);
    } on SyncWorkerException catch (e) {
      throw MailConnectionException(e.failure.message);
    }
  }
}

/// Errors cross the isolate boundary as plain values.
Object _sendable(Object error) => switch (error) {
  BodyUnavailableException() => error,
  ArgumentError(:final message) => ArgumentError(message?.toString()),
  _ => SyncWorkerException(SyncFailure.from(error)),
};

/// Asks the UI isolate for passwords.
final class _RemoteCredentials implements CredentialProvider {
  _RemoteCredentials(this._reply);

  final SendPort _reply;
  final _waiting = <int, Completer<String>>{};
  int _nextId = 0;

  @override
  Future<String> passwordFor(Account account) {
    final id = _nextId++;
    final completer = _waiting[id] = Completer<String>();
    _reply.send(_PasswordRequest(id, account));
    return completer.future;
  }

  void answer(_PasswordReply reply) {
    final completer = _waiting.remove(reply.id);
    if (completer == null) return;
    if (reply.password case final password?) {
      completer.complete(password);
    } else {
      completer.completeError(
        SyncWorkerException(
          reply.failure ??
              const SyncFailure(SyncFailureKind.authentication, 'no password'),
        ),
      );
    }
  }
}

/// Asks the UI isolate for the sync code, each time it is needed.
final class _RemoteSyncCodes implements SyncCodeProvider {
  _RemoteSyncCodes(this._reply);

  final SendPort _reply;
  final _waiting = <int, Completer<String?>>{};
  int _nextId = 0;

  @override
  Future<String?> syncCode() {
    final id = _nextId++;
    final completer = _waiting[id] = Completer<String?>();
    _reply.send(_SyncCodeRequest(id));
    return completer.future;
  }

  void answer(_SyncCodeReply reply) =>
      _waiting.remove(reply.id)?.complete(reply.code);
}

// ---------------------------------------------------------------- messages

final class _Boot {
  const _Boot(this.config, this.replyTo);

  final SyncWorkerConfig config;
  final SendPort replyTo;
}

final class _Ready {
  const _Ready(this.commands);

  final SendPort commands;
}

final class _Request {
  const _Request(this.id, this.command);

  final int id;
  final _Command command;
}

final class _Reply {
  const _Reply(this.id, this.value);

  final int id;
  final Object? value;
}

final class _Failed {
  const _Failed(this.id, this.error);

  final int id;
  final Object error;
}

final class _Event {
  const _Event(this.event);

  final SyncEvent event;
}

final class _PasswordRequest {
  const _PasswordRequest(this.id, this.account);

  final int id;
  final Account account;
}

final class _SyncCodeRequest {
  const _SyncCodeRequest(this.id);

  final int id;
}

final class _SyncCodeReply {
  const _SyncCodeReply(this.id, this.code);

  final int id;
  final String? code;
}

final class _PasswordReply {
  const _PasswordReply(this.id, this.password, this.failure);

  final int id;
  final String? password;
  final SyncFailure? failure;
}

sealed class _Command {
  const _Command();
}

final class _ForgetAppData extends _Command {
  const _ForgetAppData();
}

final class _Start extends _Command {
  const _Start();
}

final class _Stop extends _Command {
  const _Stop();
}

final class _SyncNow extends _Command {
  const _SyncNow(this.accountId);

  final AccountId? accountId;
}

final class _SyncFolder extends _Command {
  const _SyncFolder(this.mailboxId);

  final MailboxId mailboxId;
}

final class _RequestSync extends _Command {
  const _RequestSync(this.accountId, this.mailboxIds);

  final AccountId accountId;

  /// Null for every folder.
  final Set<MailboxId>? mailboxIds;
}

final class _CheckInboxes extends _Command {
  const _CheckInboxes();
}

final class _Reconnect extends _Command {
  const _Reconnect();
}

final class _SyncAt extends _Command {
  const _SyncAt(this.accountId, this.at, this.mailboxIds);

  final AccountId accountId;
  final DateTime at;

  /// Null for every folder.
  final Set<MailboxId>? mailboxIds;
}

final class _LoadBody extends _Command {
  const _LoadBody(
    this.messageId, {
    this.background = false,
    this.textOnly = false,
  });

  final MessageId messageId;
  final bool background;
  final bool textOnly;
}

final class _Resort extends _Command {
  const _Resort();
}

final class _CountSearchWords extends _Command {
  const _CountSearchWords();
}

final class _LookUpFiles extends _Command {
  const _LookUpFiles(this.messageIds);

  final List<MessageId> messageIds;
}

final class _FetchOlder extends _Command {
  const _FetchOlder(this.mailboxId, this.count);

  final MailboxId mailboxId;
  final int count;
}

final class _SearchServer extends _Command {
  const _SearchServer(this.accountId, this.text, this.filters);

  final AccountId accountId;
  final String text;
  final SearchFilters filters;
}

final class _CreateFolder extends _Command {
  const _CreateFolder(this.accountId, this.name);

  final AccountId accountId;
  final String name;
}

final class _ReadVacation extends _Command {
  const _ReadVacation(this.account);

  final Account account;
}

final class _WriteVacation extends _Command {
  const _WriteVacation(this.account, this.reply, this.zone);

  final Account account;
  final VacationReply reply;
  final Duration zone;
}

final class _BackfillVectors extends _Command {
  const _BackfillVectors(this.policy, {required this.recentOnly});

  final BackfillPolicy policy;
  final bool recentOnly;
}

final class _PrefetchText extends _Command {
  const _PrefetchText(this.since, this.max);

  final DateTime? since;
  final int? max;
}

final class _FreeTextOnly extends _Command {
  const _FreeTextOnly(this.keepOpenedSince, {this.receivedBefore});

  final DateTime keepOpenedSince;
  final DateTime? receivedBefore;
}

final class _AccountsChanged extends _Command {
  const _AccountsChanged();
}

final class _Shutdown extends _Command {
  const _Shutdown();
}
