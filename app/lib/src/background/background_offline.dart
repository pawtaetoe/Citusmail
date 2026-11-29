// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:mail_embed/mail_embed.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_sync/mail_sync.dart';

import '../services/app_services.dart';
import '../services/embedding_model.dart';
import '../services/offline_mail.dart';
import '../services/secret_store.dart';
import 'background_vectors.dart';

/// Android: "Available offline" while the app is closed. OfflineMailWorker
/// (WorkManager: an unmetered network, charging, the battery not low; its
/// own constraints, which need no permission) runs [runOnce] in a
/// background engine, which downloads the text of recent mail, never its
/// attachments ([TextPrefetch]), newest first. Before each batch the
/// phone is asked again ([offlinePace] of [BackgroundVectors.power]):
/// off Wi-Fi, unplugged, low or in battery saving, it stops; WorkManager
/// stopping the work stops it after the batch under way. Resumable: the
/// next run goes on with the rest.
///
/// One set of connections per account and process: while the app's
/// engine syncs, it does the work itself (asked through
/// "prefetchElsewhere"), and while Instant mail's runs, that engine does
/// ([runInstead]); only with neither does this engine connect.
abstract final class BackgroundOffline {
  static const _task = MethodChannel('citusmail/background-task');

  /// How long one run may go on (WorkManager allows 10 minutes).
  static const budget = Duration(minutes: 8);

  /// One pass of [store]'s range ([OfflineRange]) with [engine], while
  /// [power] allows ([offlinePace]), until done, [stopped] or [budget].
  static Future<PrefetchResult> run(
    MailStore store,
    SyncEngine engine, {
    required Future<PowerState> Function() power,
    bool Function()? stopped,
    DateTime? now,
  }) async {
    final range = OfflineRange.read(store);
    if (!range.on) return PrefetchResult.none;
    final clock = Stopwatch()..start();
    return engine.prefetchText(
      since: range.since(now ?? DateTime.now()),
      policy: () async => offlinePace(await power(), android: true),
      stopped: () => (stopped?.call() ?? false) || clock.elapsed > budget,
    );
  }

  /// In Instant mail's engine, asked by the worker: one pass with it.
  static Future<bool> runInstead(MailStore store, SyncEngine engine) async {
    final result = await run(store, engine, power: BackgroundVectors.power);
    debugPrint('offline mail (instant): $result');
    return true;
  }

  /// Whether the app's or Instant mail's engine took the work.
  static Future<bool> _elsewhere() async {
    try {
      return await _task
              .invokeMethod<bool>('prefetchElsewhere')
              .timeout(budget) ??
          false;
    } on TimeoutException {
      return true;
    } on Object {
      return false;
    }
  }

  /// One run, in OfflineMailWorker's engine; tells Android when done.
  static Future<void> runOnce() async {
    var stop = false;
    _task.setMethodCallHandler((call) async {
      // Stopped by WorkManager, or the app's engine started syncing.
      if (call.method == 'stop' ||
          (call.method == 'appSyncing' && call.arguments == true)) {
        stop = true;
      }
      return null;
    });
    try {
      // Nothing is opened unless it may run now.
      if (offlinePace(await BackgroundVectors.power(), android: true) == null) {
        return;
      }
      if (await _elsewhere()) return;
      final opened = await AppStartup.openExisting();
      if (opened == null) return;
      final (store, secrets) = opened;
      try {
        if (!OfflineRange.read(store).on) return;
        final vectors = MailVectors(
          store,
          LazyEmbedder(EmbeddingModel.loader()),
        );
        final engine = SyncEngine(
          store,
          DefaultMailConnector(KeychainCredentials(secrets)),
          syncCodes: KeychainSyncCodes(secrets),
          vectors: vectors,
        );
        try {
          final result = await run(
            store,
            engine,
            power: BackgroundVectors.power,
            stopped: () => stop,
          );
          debugPrint('offline mail: $result');
        } finally {
          await engine.dispose();
        }
      } finally {
        store.close();
      }
    } on Object catch (e) {
      debugPrint('offline mail: ${e.runtimeType}');
    } finally {
      _task.setMethodCallHandler(null);
      await _task.invokeMethod<void>('done', true);
    }
  }
}
