// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_sync/mail_sync.dart';

import '../features/inbox/state/message_reads.dart';
import 'embedding_model.dart';
import 'store_reader.dart';

/// Downloads the text of up to `max` emails since `since` (the sync
/// worker's [SyncWorker.prefetchText]).
typedef TextPrefetcher = Future<PrefetchResult> Function({
  DateTime? since,
  int? max,
});

/// How long "Available offline" waits between two batches for [power],
/// or null when it may not run now ([offlinePause] says why). The same
/// rules in the app and in Android's background work:
///
/// - Android: only on a network that isn't metered (Wi-Fi), while
///   charging, with the battery not low and battery saving off;
/// - a desktop: not on battery or in battery saving (as the vectors'
///   backfill), briskly on mains, slowly when the power can't be told;
///   never on a network the system says is metered.
Duration? offlinePace(PowerState power, {required bool android}) {
  if (offlinePause(power, android: android) != null) return null;
  if (android) return const Duration(milliseconds: 500);
  return switch (power.charging) {
    true => const Duration(seconds: 1),
    _ => const Duration(seconds: 5),
  };
}

/// Why "Available offline" may not run now on [power], or null when it
/// may ([offlinePace]).
OfflinePause? offlinePause(PowerState power, {required bool android}) {
  if (power.powerSave) return OfflinePause.batterySaver;
  if (power.batteryLow) return OfflinePause.batteryLow;
  if (android) {
    final charging = power.charging == true;
    final wifi = power.unmetered == true;
    if (!charging && !wifi) return OfflinePause.chargingOnWifi;
    if (!charging) return OfflinePause.charging;
    if (!wifi) return OfflinePause.wifi;
    return null;
  }
  if (power.unmetered == false) return OfflinePause.wifi;
  if (power.charging == false) return OfflinePause.charging;
  return null;
}

/// What "Available offline" waits for.
enum OfflinePause {
  /// Android: both charging and Wi-Fi.
  chargingOnWifi,

  /// Charging (Android), or mains power (a computer).
  charging,

  /// A network that isn't metered.
  wifi,
  batterySaver,
  batteryLow,
}

/// What "Available offline" is doing, for Settings.
enum OfflineActivity {
  /// Off, or not run yet since the app started.
  idle,
  downloading,

  /// Waiting for the device's power or network ([OfflineMail.paused]).
  paused,

  /// All the mail in the range has its text.
  done,

  /// No server could be reached, or the worker failed; tried again after
  /// the next sync.
  failed,
}

/// "Available offline" while the app runs: the text of recent mail
/// ([OfflineRange], the last 90 days unless chosen otherwise), never its
/// attachments, downloaded in the sync worker ([TextPrefetch]) in small
/// batches as background work, a little after start-up and after each
/// sync that brings new mail, while [offlinePace] allows. When the power
/// or network stops it ([OfflinePause]), it starts again on a change of
/// them ([powerChanges], Android's broadcasts) or after the next sync
/// (which a desktop's plug-in or the app's return is followed by), so
/// nothing is polled. Android does
/// the rest of it in WorkManager (`OfflineMailWorker`) while the phone
/// charges on Wi-Fi.
///
/// Also what Settings shows: the space it takes ([space]) and "Free up
/// space" ([freeUpSpace]).
final class OfflineMail extends ChangeNotifier {
  OfflineMail(
    this._store, {
    required this._prefetch,
    required this._free,
    required this._power,
    this._powerChanges,
    bool? android,
    this._reads,
    this.batch = 25,
    this.delay = const Duration(seconds: 10),
    this.firstDelay = const Duration(seconds: 30),
    DateTime Function()? now,
  }) : _android = android ?? Platform.isAndroid,
       _now = now ?? DateTime.now;

  final MailStore _store;
  final TextPrefetcher _prefetch;
  final Future<int> Function(DateTime keepOpenedSince) _free;
  final Future<PowerState> Function() _power;

  /// Fires when the device's power or network changes; listened to only
  /// while [paused].
  final Stream<void> Function()? _powerChanges;
  final bool _android;
  final StoreReader? _reads;
  final DateTime Function() _now;

  /// Emails per call to the worker; the power and network are asked
  /// again before each.
  final int batch;

  /// How long a request waits for more (several syncs end close
  /// together).
  final Duration delay;

  /// The first run after [start].
  final Duration firstDelay;

  /// Emails opened within this are kept by [freeUpSpace].
  static const keepOpened = Duration(days: 30);

  Timer? _timer;
  StreamSubscription<SyncEvent>? _events;
  StreamSubscription<void>? _changes;
  bool _running = false;
  bool _again = false;
  bool _started = false;
  bool _stopped = false;
  int _fetched = 0;
  OfflineActivity _activity = OfflineActivity.idle;
  OfflinePause? _paused;

  /// How far back the text of mail is kept on this device.
  OfflineRange get range => OfflineRange.read(_store);
  set range(OfflineRange value) {
    OfflineRange.setting.write(_store.settings, value);
    if (value.on) {
      // A wider range has more to download.
      if (_activity == OfflineActivity.done) _activity = OfflineActivity.idle;
      request(after: const Duration(seconds: 1));
    } else {
      // A run under way ends after the batch in the worker.
      _timer?.cancel();
      _timer = null;
      _again = false;
      _setPaused(null);
      _activity = OfflineActivity.idle;
    }
    notifyListeners();
  }

  /// Whether a run is going on.
  bool get running => _running;

  /// Whether the phone's rules apply ([offlinePace]).
  bool get android => _android;

  /// What it is doing now (idle while off).
  OfflineActivity get activity => range.on ? _activity : OfflineActivity.idle;

  /// What it waits for while [activity] is paused.
  OfflinePause? get paused => range.on ? _paused : null;

  /// Asks the power once (Settings opened): shows it paused, or starts a
  /// run, when the power or network changed while nothing listened.
  Future<void> check() async {
    if (!range.on || _running || _stopped) return;
    final pause = offlinePause(await _power(), android: _android);
    if (!range.on || _running || _stopped) return;
    if (pause != null) {
      _activity = OfflineActivity.paused;
      _setPaused(pause);
      notifyListeners();
    } else if (_activity == OfflineActivity.paused) {
      _setPaused(null);
      _activity = OfflineActivity.idle;
      notifyListeners();
      request(after: const Duration(seconds: 1));
    }
  }

  /// Emails whose text was downloaded since the app started.
  int get fetched => _fetched;

  /// A run a little after now, and after each sync that brings new mail.
  void start(Stream<SyncEvent> events) {
    _started = true;
    _stopped = false;
    _events ??= events.listen((event) {
      if (event is! AccountSynced) return;
      final waiting = switch (_activity) {
        OfflineActivity.paused || OfflineActivity.failed => true,
        _ => false,
      };
      if (waiting ||
          event.report.mailboxes.values.any(
            (r) => r.added + r.backfilled > 0,
          )) {
        request();
      }
    });
    request(after: firstDelay);
  }

  /// A run soon; nothing while it is off or before [start].
  void request({Duration? after}) {
    if (!_started || _stopped || !range.on) return;
    if (_running) {
      _again = true;
      return;
    }
    _timer?.cancel();
    _timer = Timer(after ?? delay, () {
      _timer = null;
      unawaited(run());
    });
  }

  /// Whether it may run now, and how fast.
  Future<Duration?> pace() async =>
      offlinePace(await _power(), android: _android);

  /// Downloads batches until nothing is left in the range, the power or
  /// network says stop, it is turned off, or no server can be reached.
  /// The range and the power are read again before each batch. Returns
  /// how many emails' text was stored.
  Future<int> run() async {
    if (_running || _stopped || !range.on) return 0;
    _running = true;
    _again = false;
    var count = 0;
    var activity = OfflineActivity.idle;
    OfflinePause? pause;
    try {
      while (!_stopped) {
        final power = await _power();
        final range = this.range;
        if (_stopped || !range.on) break;
        final wait = offlinePace(power, android: _android);
        if (wait == null) {
          pause = offlinePause(power, android: _android);
          activity = OfflineActivity.paused;
          break;
        }
        if (activity != OfflineActivity.downloading) {
          activity = _activity = OfflineActivity.downloading;
          _setPaused(null);
          notifyListeners();
        }
        final result = await _prefetch(since: range.since(_now()), max: batch);
        count += result.fetched;
        _fetched += result.fetched;
        if (result.left == 0) {
          activity = OfflineActivity.done;
        } else if (result.fetched == 0) {
          activity = result.stoppedEarly
              ? OfflineActivity.idle
              : OfflineActivity.failed;
        }
        if (result.fetched > 0) notifyListeners();
        if (activity != OfflineActivity.downloading) break;
        await Future<void>.delayed(wait);
      }
    } on Object catch (e) {
      // Tried again after the next sync.
      debugPrint('offline mail: ${e.runtimeType}');
      activity = OfflineActivity.failed;
    } finally {
      _running = false;
      if (!_stopped) {
        _activity = activity == OfflineActivity.downloading
            ? OfflineActivity.idle
            : activity;
        _setPaused(activity == OfflineActivity.paused ? pause : null);
        notifyListeners();
        if (_again) request();
      }
    }
    return count;
  }

  /// Listens for the device's power and network while [pause] is set.
  void _setPaused(OfflinePause? pause) {
    _paused = pause;
    if (pause == null || _stopped) {
      unawaited(_changes?.cancel());
      _changes = null;
    } else {
      _changes ??= _powerChanges?.call().listen((_) => request());
    }
  }

  /// How many emails have their text kept for offline reading, and the
  /// bytes it takes (read off the UI isolate).
  Future<({int count, int bytes})> space() => switch (_reads) {
    final reads? => reads.run(_spaceTask()),
    null => Future.value(_store.messages.textOnlySpace()),
  };

  /// "Free up space": removes the text kept for offline reading, but of
  /// the emails opened in the last [keepOpened]; the emails stay, with
  /// their previews. Returns how many were removed.
  Future<int> freeUpSpace() async {
    final removed = await _free(_now().subtract(keepOpened));
    if (removed > 0) MessageReads.bodiesRemoved(_store);
    notifyListeners();
    return removed;
  }

  /// Stops (the app is closing); a batch under way ends in the worker.
  void stop() {
    _stopped = true;
    _timer?.cancel();
    _timer = null;
    unawaited(_events?.cancel());
    _events = null;
    unawaited(_changes?.cancel());
    _changes = null;
  }

  @override
  void dispose() {
    stop();
    super.dispose();
  }
}

/// [MessageRepository.textOnlySpace] as a [StoreTask].
StoreTask<({int count, int bytes})> _spaceTask() =>
    (store) => store.messages.textOnlySpace();
