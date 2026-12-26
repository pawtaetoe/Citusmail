// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:mail_ai/mail_ai.dart';
import 'package:mail_compose/mail_compose.dart';
import 'package:mail_embed/mail_embed.dart' show EmbeddingBytes;
import 'package:mail_oauth/mail_oauth.dart';
import 'package:mail_setup/mail_setup.dart';
import 'package:mail_sort/mail_sort.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_sync/mail_sync.dart';
import 'package:mail_unsubscribe/mail_unsubscribe.dart';
import 'package:mail_web/mail_web.dart';
import 'package:path_provider/path_provider.dart';

import '../background/background_mail.dart';
import '../features/reader/state/summaries.dart';
import '../features/security/state/app_lock.dart';
import '../features/security/state/pin_hasher.dart';
import 'account_attention.dart';
import 'ai_assistant.dart';
import 'ai_sorter.dart';
import 'app_settings.dart';
import 'auto_reader.dart';
import 'device_sync.dart';
import 'embedding_model.dart';
import 'link_safety.dart';
import 'mail_notifier.dart';
import 'offline_mail.dart';
import 'power_changes.dart';
import 'remote_images.dart';
import 'secret_store.dart';
import 'shown_notices.dart';
import 'store_reader.dart';
import 'virus_total_checks.dart';

/// Everything the running app uses.
///
/// The UI reads the encrypted store directly (fast, synchronous queries);
/// syncing, downloading messages and replaying offline changes happen in
/// the background [worker], which has its own connection to the same file.
final class AppServices {
  factory AppServices(
    MailStore store,
    SecretStore secrets,
    SyncWorker worker, {
    WebClient? web,
    Biometrics? biometrics,
    String? databasePath,
    DatabaseKey? databaseKey,
    int pinRounds = PinHasher.iterations,
    AiProviderFactory? aiProviders,
    EmbeddingBytes? embeddingModel,
    VacationResponder? vacation,
  }) => AppServices._(
    store,
    secrets,
    worker,
    web ?? WebClient(),
    AppLock(store, secrets, biometrics: biometrics, pinRounds: pinRounds),
    databasePath,
    AiAssistant(store, secrets, providers: aiProviders),
    databasePath != null && databaseKey != null
        ? StoreReader.isolate(
            databasePath,
            databaseKey,
            fallback: store,
            embeddingModel: embeddingModel,
          )
        : StoreReader.inline(store),
    // In the worker: a save takes turns with the server rules' changes.
    vacation ?? worker.vacation,
  );

  AppServices._(
    this.store,
    this.secrets,
    this.worker,
    WebClient web,
    this.lock,
    this._databasePath,
    this.ai,
    this.reads,
    this.vacation,
  ) : deviceSync = DeviceSync(store, secrets, worker),
      attention = AccountAttention(worker.events),
      virusTotal = VirusTotalChecks(store, secrets, web),
      linkSafety = LinkSafety(
        store,
        secrets,
        web,
        listFile: _databasePath == null
            ? null
            : File('${File(_databasePath).parent.path}/safebrowsing.bin'),
      ),
      actions = MailActions(store, undoWindow: const Duration(seconds: 5)),
      oneClick = OneClickUnsubscriber(web),
      images = RemoteImages(web),
      drafts = DraftStore(store),
      sender = Sender(store),
      replies = ReplyBuilder(store),
      settings = AppSettings(store),
      // The other emails of a conversation: their text alone.
      summaries = MessageSummaries(store, ai, loadBody: worker.loadText),
      autoRead = AutoReader(store, worker.loadBodyInBackground, reads: reads),
      offlineMail = OfflineMail(
        store,
        prefetch: worker.prefetchText,
        free: worker.freeTextOnly,
        prune: (before, keep) =>
            worker.freeTextOnly(keep, receivedBefore: before),
        power: devicePower,
        powerChanges: Platform.isAndroid ? PowerChanges.android : null,
        reads: reads,
      ),
      aiSort = AiSorter(store, ai, worker.loadBodyInBackground) {
    // Summaries are forgotten when the user turns them off.
    ai.whenTurnedOff(AiFeatures.summaries.id, summaries.forgetAll);
    aiSort.onSorted = () => resorted.value++;
    // Preferences synced from the user's other devices show at once.
    _syncEvents = worker.events.listen((event) {
      if (event is AccountSynced) {
        if (event.report.appData case final exchange?) {
          settings.syncApplied(exchange.changes);
        }
      }
    });
  }

  late final StreamSubscription<SyncEvent> _syncEvents;

  final MailStore store;
  final SecretStore secrets;
  final SyncWorker worker;
  final String? _databasePath;

  /// Long reads off the UI isolate (the finders, the summary line,
  /// reading ahead): with their own connection when the store has a file
  /// and its key is known.
  final StoreReader reads;

  /// The app lock (PIN, biometrics, when to lock).
  final AppLock lock;

  /// App data sync between the user's devices.
  final DeviceSync deviceSync;

  /// Accounts whose server refused the password or sign-in.
  final AccountAttention attention;

  /// Optional Google Safe Browsing link checks (off by default).
  final LinkSafety linkSafety;

  /// Optional VirusTotal lookups with the user's key (off by default).
  final VirusTotalChecks virusTotal;

  /// The optional AI assistant with the user's own key (every feature off
  /// by default). Features get their provider from
  /// [AiAssistant.providerFor], which is null while they are off.
  final AiAssistant ai;

  /// "Summarise" in the reader (an [ai] feature, off by default).
  final MessageSummaries summaries;

  /// Local changes (read, pin, move, delete); the worker sends them on.
  final MailActions actions;

  /// Writing mail: drafts, sending with undo, replies and forwards.
  final DraftStore drafts;
  final Sender sender;
  final ReplyBuilder replies;

  /// One-click unsubscribe requests (the only HTTPS the app sends to
  /// servers named in mail; see packages/mail_web).
  final OneClickUnsubscriber oneClick;

  /// Images the user chose to load (same hardened client).
  final RemoteImages images;

  /// The user's app settings (notifications, instant mail).
  final AppSettings settings;

  /// Receipts, bills and booking emails read ahead of time for the pages
  /// (started by the mail screen).
  final AutoReader autoRead;

  /// The AI assistant's "Sorting backup" (off by default; started by the
  /// mail screen): new mail the rules can't place, sorted after a sync.
  final AiSorter aiSort;

  /// "Available offline": the text of recent mail, never its attachments,
  /// downloaded ahead of time (started by the mail screen).
  final OfflineMail offlineMail;

  /// The out-of-office reply on each account's mail server.
  final VacationResponder vacation;

  /// The device's power and network, for the work done only while it
  /// can spare them: Android's from the platform, a desktop's from the
  /// system ([DesktopPower]).
  static Future<PowerState> devicePower() =>
      Platform.isAndroid ? BackgroundMail.power() : DesktopPower.read();

  /// Changes when stored mail was sorted again ([resortWhenIdle]): the
  /// lists and counts are read again.
  final resorted = ValueNotifier<int>(0);

  /// Sorts mail stored by an older version (or with older rules) again
  /// from its stored headers. The sync worker does it, in its own isolate,
  /// so the screen never waits for it; this only waits for the first frame
  /// and [idle] more, so start-up isn't slowed either. An interrupted run
  /// carries on next time. Returns how many messages were looked at.
  Future<int> resortWhenIdle({
    Duration idle = const Duration(seconds: 2),
  }) async {
    try {
      if (!Resorter(store).isNeeded) return 0;
      await SchedulerBinding.instance.endOfFrame;
      await Future<void>.delayed(idle);
      if (_disposing != null) return 0;
      final count = await worker.resortIfNeeded();
      if (_disposing == null && count > 0) resorted.value++;
      return count;
    } on Object catch (e) {
      // Tried again at the next start.
      debugPrint('resort: ${e.runtimeType}');
      return 0;
    }
  }

  /// Counts the search words of mail stored by a version without them,
  /// for correcting typos in search ([SearchWordsRepository.addPending]).
  /// Like [resortWhenIdle]: in the sync worker, after the first frame and
  /// [idle] more. Returns how many messages were counted.
  Future<int> countSearchWordsWhenIdle({
    Duration idle = const Duration(seconds: 2),
  }) async {
    try {
      if (!store.searchWords.hasPending) return 0;
      await SchedulerBinding.instance.endOfFrame;
      await Future<void>.delayed(idle);
      if (_disposing != null) return 0;
      return await worker.countSearchWords();
    } on Object catch (e) {
      // Tried again at the next start; search still finds exact matches.
      debugPrint('search words: ${e.runtimeType}');
      return 0;
    }
  }

  /// Makes the vectors of stored mail that has none yet (mail from
  /// before this version, or stored by the Android background check), in
  /// the sync worker, after the first frame and [idle] more:
  ///
  /// - on a desktop, all of it, newest first, at a pace set by its power
  ///   ([desktopBackfillPolicy]: briskly on mains, slowly when it can't be
  ///   told, not on battery), asked before each page; tried again every
  ///   [every] while the app runs, until none is left;
  /// - on Android only the last week's (at most 500), and not in battery
  ///   saving: the rest is done by WorkManager while the phone charges
  ///   ([BackgroundMail.runVectorBackfill]).
  ///
  /// Returns how many were embedded.
  Future<int> embedWhenIdle({
    Duration idle = const Duration(seconds: 5),
    Duration every = const Duration(minutes: 15),
    @visibleForTesting BackfillPolicy? policy,
  }) async {
    try {
      await SchedulerBinding.instance.endOfFrame;
      await Future<void>.delayed(idle);
      if (Platform.isAndroid) {
        if (_disposing != null || (await BackgroundMail.power()).powerSave) {
          return 0;
        }
        final result = await worker.backfillVectors(
          policy: policy ?? catchUpPolicy,
          recentOnly: true,
        );
        return result?.embedded ?? 0;
      }
      // The worker counts what is left: nothing is read here.
      var embedded = 0;
      while (_disposing == null) {
        final result = await worker.backfillVectors(
          policy: policy ?? desktopBackfillPolicy,
        );
        embedded += result?.embedded ?? 0;
        if (result == null || result.left <= 0) break;
        await Future<void>.delayed(every);
      }
      return embedded;
    } on Object catch (e) {
      // Tried again at the next start; nothing needs the vectors.
      debugPrint('vectors: ${e.runtimeType}');
      return 0;
    }
  }

  /// Saves a verified account: settings in the encrypted store, password in
  /// the keychain. If the keychain write fails, the account is removed
  /// again so no account exists without its password.
  Future<Account> addAccount(
    DiscoveredSettings settings,
    String password, {
    String? displayName,
  }) async {
    return _add(
      NewAccount(
        email: settings.email,
        displayName: displayName,
        username: settings.username,
        imap: ServerSettings(
          host: settings.imap.host,
          port: settings.imap.port,
          security: settings.imap.security,
        ),
        smtp: ServerSettings(
          host: settings.smtp.host,
          port: settings.smtp.port,
          security: settings.smtp.security,
        ),
      ),
      password,
    );
  }

  /// Saves an account that signs in with [provider]: settings in the
  /// encrypted store, [tokens] in the keychain (removed again if that
  /// fails, so no account exists without its sign-in).
  Future<Account> addOAuthAccount(
    DiscoveredSettings settings,
    OAuthProvider provider,
    OAuthTokens tokens, {
    String? displayName,
  }) async {
    return _add(
      NewAccount(
        email: settings.email,
        displayName: displayName,
        username: settings.username,
        imap: ServerSettings(
          host: settings.imap.host,
          port: settings.imap.port,
          security: settings.imap.security,
        ),
        smtp: ServerSettings(
          host: settings.smtp.host,
          port: settings.smtp.port,
          security: settings.smtp.security,
        ),
        oauthProvider: provider.id,
      ),
      tokens.toJson(),
    );
  }

  /// Adds [account] with its [secret]. One of the same address that came
  /// from another device and waits for sign-in here is signed in instead,
  /// with these settings.
  Future<Account> _add(NewAccount account, String secret) async {
    final waiting = store.accounts
        .all()
        .where(
          (a) =>
              a.needsSignIn &&
              a.email.toLowerCase() == account.email.toLowerCase(),
        )
        .firstOrNull;
    if (waiting == null) {
      final added = store.accounts.add(account);
      try {
        await secrets.write(added.keychainKey, secret);
      } on Object {
        store.accounts.remove(added.id);
        rethrow;
      }
      await worker.accountsChanged();
      return added;
    }
    await secrets.write(waiting.keychainKey, secret);
    store.transaction(() {
      store.accounts.update(
        Account(
          id: waiting.id,
          email: waiting.email,
          displayName: account.displayName ?? waiting.displayName,
          username: account.username,
          imap: account.imap,
          smtp: account.smtp,
          sortOrder: waiting.sortOrder,
          createdAt: waiting.createdAt,
        ),
      );
      store.accounts.setSignIn(
        waiting.id,
        oauthProvider: account.oauthProvider,
      );
      store.accounts.markSignedIn(waiting.id);
    });
    attention.clear(waiting.id);
    await worker.accountsChanged();
    return store.accounts.byId(waiting.id)!;
  }

  /// Replaces an account's password or OAuth tokens (already checked with
  /// a real login) and checks for mail with them right away. The sync
  /// engine logs in in the background again (it stopped after a refused
  /// login).
  Future<void> replaceSecret(Account account, String secret) async {
    await secrets.write(account.keychainKey, secret);
    // One that came from another device works here from now on.
    store.accounts.markSignedIn(account.id);
    attention.clear(account.id);
    await worker.accountsChanged();
    try {
      await worker.syncNow(account.id);
    } on SyncWorkerException {
      // Shown through the account's sync status.
    }
  }

  /// Moves an account that signed in with OAuth (Google, in a build
  /// without Google sign-in) to [password], already checked with a real
  /// login: the store says "password" and the keychain holds it, in place
  /// of the tokens. Mail, folders and settings stay. If the keychain write
  /// fails, the account keeps its OAuth sign-in.
  Future<void> useAppPassword(Account account, String password) async {
    if (!account.usesOAuth) return replaceSecret(account, password);
    final previous = account.oauthProvider;
    store.accounts.setSignIn(account.id);
    try {
      await secrets.write(account.keychainKey, password);
    } on Object {
      store.accounts.setSignIn(account.id, oauthProvider: previous);
      rethrow;
    }
    store.accounts.markSignedIn(account.id);
    attention.clear(account.id);
    await worker.accountsChanged();
    try {
      await worker.syncNow(account.id);
    } on SyncWorkerException {
      // Shown through the account's sync status.
    }
  }

  /// Removes an account, everything stored for it, and its password. Its
  /// notifications are taken down through [notifier] (none: only what was
  /// noted about them goes).
  Future<void> removeAccount(Account account, {MailNotifier? notifier}) async {
    // Before its mail goes: the notes name its messages.
    if (notifier != null) {
      await notifier.forgetAccount(store, account.id);
    } else {
      ShownNotices(store).forget(account.id);
    }
    // Other devices learn of it: one waiting for sign-in there goes too.
    store.accounts.removeAndRecord(account);
    await secrets.delete(account.keychainKey);
    attention.clear(account.id);
    await worker.accountsChanged();
  }

  Future<void>? _disposing;

  /// Stops the worker and closes the store. Safe to call more than once:
  /// every caller waits for the same shutdown.
  Future<void> dispose() => _disposing ??= _close();

  Future<void> _close() async {
    await _syncEvents.cancel();
    await attention.dispose();
    autoRead.stop();
    offlineMail.stop();
    aiSort.stop();
    lock.dispose();
    await reads.dispose();
    await worker.close();
    store.close();
    _closed = true;
  }

  bool _closed = false;

  /// Whether [dispose] has finished.
  bool get closed => _closed;

  /// "Forgot PIN": removes everything on this device: every account and
  /// its password, the user's own keys and app registrations, the local
  /// mail, the database key and the PIN. Mail on the servers is
  /// untouched; the user adds their accounts again. The PIN goes last,
  /// so a wipe stopped part-way leaves the mail locked or gone.
  Future<void> resetEverything() async {
    final accounts = store.accounts.all();
    await dispose();
    for (final account in accounts) {
      await secrets.delete(account.keychainKey);
    }
    await secrets.delete(KeychainSyncCodes.key);
    await secrets.delete(VirusTotalChecks.keychainKey);
    await secrets.delete(LinkSafety.keychainKey);
    final clients = OwnOAuthClients(secrets);
    for (final provider in OAuthProvider.all) {
      await clients.forget(provider.id);
    }
    await ai.forgetKeys();
    final path = _databasePath;
    if (path != null) await AppStartup.resetLocalData(path, secrets: secrets);
    await secrets.delete(AppLock.pinKey);
  }
}

/// How app start-up went.
sealed class StartupResult {
  const StartupResult();
}

final class StartupReady extends StartupResult {
  const StartupReady(this.services);

  final AppServices services;
}

/// No usable keychain: nothing secret can be stored safely.
final class StartupKeychainUnavailable extends StartupResult {
  const StartupKeychainUnavailable(this.detail);

  final String detail;
}

/// The local data cannot be opened (its key is gone or does not match).
/// Mail can be downloaded again; only unsent local changes are lost.
final class StartupDataUnreadable extends StartupResult {
  const StartupDataUnreadable(this.databasePath);

  final String databasePath;
}

/// The SQLite library cannot encrypt: refuse to store mail.
final class StartupEncryptionUnavailable extends StartupResult {
  const StartupEncryptionUnavailable(this.detail);

  final String detail;
}

/// Opens the encrypted store with the key from the keychain, creating both
/// on first run.
abstract final class AppStartup {
  static const _databaseKeyName = 'database-key';

  /// The database in [directory]. Versions before the rename called it
  /// `fmail.db`: such a database (with its WAL and shared-memory files) is
  /// moved to the new name once, so mail and accounts carry over. The key
  /// in the keychain is unchanged.
  static String databasePath(Directory directory) {
    String inDir(String name) =>
        '${directory.path}${Platform.pathSeparator}$name';
    final path = inDir('citusmail.db');
    final old = inDir('fmail.db');
    if (!File(path).existsSync() && File(old).existsSync()) {
      // The main file last: until it moves, the next start finishes the
      // move. Another process (background sync) may be doing the same.
      for (final suffix in ['-wal', '-shm', '']) {
        try {
          final file = File('$old$suffix');
          if (file.existsSync()) file.renameSync('$path$suffix');
        } on FileSystemException {
          // Moved by the other process, or retried next start.
        }
      }
    }
    return path;
  }

  static Future<StartupResult> open({SecretStore? secrets}) async {
    final keychain = secrets ?? KeychainSecretStore();
    final directory = await getApplicationSupportDirectory();
    await directory.create(recursive: true);
    final path = databasePath(directory);

    try {
      final stored = await keychain.read(_databaseKeyName);
      final DatabaseKey key;
      if (stored == null) {
        if (File(path).existsSync()) {
          return StartupDataUnreadable(path); // key lost
        }
        key = DatabaseKey.generate();
        await keychain.write(_databaseKeyName, key.hex);
      } else {
        key = DatabaseKey.fromBytes(_hexToBytes(stored));
      }
      final store = MailStore.open(path, key);
      // How the background isolates read the model; nothing is read now.
      final embeddingModel = EmbeddingModel.loader();
      final SyncWorker worker;
      try {
        // Drafts left on the device (the app stopped while writing) go to
        // the server's Drafts folder with the next sync.
        DraftStore(store).moveLeftoversToServer();
        worker = await SyncWorker.spawn(
          SyncWorkerConfig(
            databasePath: path,
            key: key,
            // Read in the worker, when there is mail to embed.
            embeddingModel: embeddingModel,
          ),
          credentials: KeychainCredentials(keychain),
          syncCodes: KeychainSyncCodes(keychain),
        );
      } on Object {
        store.close();
        rethrow;
      }
      final services = AppServices(
        store,
        keychain,
        worker,
        databasePath: path,
        databaseKey: key,
        embeddingModel: embeddingModel,
      );
      await services.lock.start();
      // Mail stored by an older version (or with older rules) is sorted
      // again once the mail screen is up, then its search words counted.
      unawaited(
        services
            .resortWhenIdle()
            .then((_) => services.countSearchWordsWhenIdle())
            .then((_) => services.embedWhenIdle()),
      );
      return StartupReady(services);
    } on SecretStoreUnavailableException catch (e) {
      return StartupKeychainUnavailable(e.message);
    } on WrongKeyException {
      return StartupDataUnreadable(path);
    } on FormatException {
      return StartupDataUnreadable(path);
    } on ArgumentError {
      return StartupDataUnreadable(path); // malformed stored key
    } on EncryptionUnavailableException catch (e) {
      return StartupEncryptionUnavailable(e.message);
    }
  }

  /// For background work: opens the existing encrypted store, or returns
  /// null if there is nothing to open (no key or no data yet) or anything
  /// is wrong. Never creates a key or a database; the app does that.
  static Future<(MailStore, SecretStore)?> openExisting() async {
    try {
      final keychain = KeychainSecretStore();
      final directory = await getApplicationSupportDirectory();
      final path = databasePath(directory);
      if (!File(path).existsSync()) return null;
      final stored = await keychain.read(_databaseKeyName);
      if (stored == null) return null;
      final key = DatabaseKey.fromBytes(_hexToBytes(stored));
      return (MailStore.open(path, key), keychain as SecretStore);
    } on Object {
      return null;
    }
  }

  /// Deletes unreadable local data and its key, so start-up can begin
  /// fresh. Accounts must then be added again.
  static Future<void> resetLocalData(
    String databasePath, {
    SecretStore? secrets,
  }) async {
    MailDatabase.destroy(databasePath);
    await (secrets ?? KeychainSecretStore()).delete(_databaseKeyName);
  }

  static List<int> _hexToBytes(String hex) {
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(hex)) {
      throw const FormatException('bad stored key');
    }
    return [
      for (var i = 0; i < hex.length; i += 2)
        int.parse(hex.substring(i, i + 2), radix: 16),
    ];
  }
}
