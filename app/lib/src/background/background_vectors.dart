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

/// Android: the vectors of mail stored without one (from before this
/// version, or by the background check), made by VectorBackfillWorker in
/// a background engine while the phone charges, its battery is not low
/// and it is idle (WorkManager's constraints; no permission). Before each
/// batch the phone is asked again ([power]): unplugged, in battery saving
/// or low, it stops; WorkManager stopping the work stops it after the
/// step under way. Resumable: the next run goes on with the rest.
abstract final class BackgroundVectors {
  static const _task = MethodChannel('citusmail/background-task');

  /// How fast it goes for [power]: briskly while charging, not at all
  /// otherwise.
  static Duration? chargingPace(PowerState power) =>
      power.charging == true && !power.powerSave && !power.batteryLow
      ? const Duration(milliseconds: 5)
      : null;

  /// The backfill of [store] with [vectors], while [power] says it may
  /// ([chargingPace]), until done or [stopped].
  static Future<BackfillResult> run(
    MailStore store,
    MailVectors vectors, {
    required Future<PowerState> Function() power,
    bool Function()? stopped,
  }) => VectorBackfill(
    store,
    vectors,
  ).run(policy: () async => chargingPace(await power()), stopped: stopped);

  /// The phone's power, from VectorBackfillWorker; unknown when it can't
  /// be asked (then nothing runs).
  static Future<PowerState> power() async {
    try {
      final p = await _task.invokeMapMethod<String, Object?>('power');
      return PowerState(
        charging: p?['charging'] as bool?,
        powerSave: p?['powerSave'] as bool? ?? false,
        batteryLow: p?['batteryLow'] as bool? ?? false,
        unmetered: p?['unmetered'] as bool?,
      );
    } on Object {
      return PowerState.unknown;
    }
  }

  /// One run, in VectorBackfillWorker's engine; tells Android when done.
  static Future<void> runOnce() async {
    var stop = false;
    _task.setMethodCallHandler((call) async {
      if (call.method == 'stop') stop = true;
      return null;
    });
    try {
      // Nothing is opened (nor the model read) unless it may run now.
      if (chargingPace(await power()) == null) return;
      final opened = await AppStartup.openExisting();
      if (opened == null) return;
      final (store, _) = opened;
      final vectors = MailVectors(store, LazyEmbedder(EmbeddingModel.loader()));
      try {
        final result = await run(
          store,
          vectors,
          power: power,
          stopped: () => stop,
        );
        debugPrint('vector backfill: $result');
      } finally {
        vectors.model.drop();
        store.close();
      }
    } on Object catch (e) {
      debugPrint('vector backfill: ${e.runtimeType}');
    } finally {
      _task.setMethodCallHandler(null);
      await _task.invokeMethod<void>('done', true);
    }
  }
}
