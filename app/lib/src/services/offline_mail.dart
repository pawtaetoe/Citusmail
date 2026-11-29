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
/// or null when it may not run now. The same rules in the app and in
/// Android's background work:
///
/// - Android: only on a network that isn't metered (Wi-Fi), while
///   charging, with the battery not low and battery saving off;
/// - a desktop: not on battery or in battery saving (as the vectors'
///   backfill), briskly on mains, slowly when the power can't be told;
///   never on a network the system says is metered.
Duration? offlinePace(PowerState power, {required bool android}) {
  if (power.powerSave || power.batteryLow) return null;
  if (power.unmetered == false) return null;
  if (android) {
    return power.charging == true && power.unmetered == true
        ? const Duration(milliseconds: 500)
        : null;
  }
  return switch (power.charging) {
    true => const Duration(seconds: 1),
    null => const Duration(seconds: 5),
    false => null,
  };
}

/// "Available offline" while the app runs: the text of recent mail
/// ([OfflineRange], the last 90 days unless chosen otherwise), never its
/// attachments, downloaded in the sync worker ([TextPrefetch]) in small
/// batches as background work, a little after start-up and after each
/// sync that brings new mail, while [offlinePace] allows. Android does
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
  bool _running = false;
  bool _again = false;
  bool _started = false;
  bool _stopped = false;
  int _fetched = 0;

  /// How far back the text of mail is kept on this device.
  OfflineRange get range => OfflineRange.read(_store);
  set range(OfflineRange value) {
    OfflineRange.setting.write(_store.settings, value);
    notifyListeners();
    if (value.on) request(after: const Duration(seconds: 1));
  }

  /// Whether a run is going on.
  bool get running => _running;

  /// Emails whose text was downloaded since the app started.
  int get fetched => _fetched;

  /// A run a little after now, and after each sync that brings new mail.
  void start(Stream<SyncEvent> events) {
    _started = true;
    _stopped = false;
    _events ??= events.listen((event) {
      if (event is AccountSynced &&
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
  /// network says stop, or no server can be reached. Returns how many
  /// emails' text was stored.
  Future<int> run() async {
    if (_running || _stopped) return 0;
    final range = this.range;
    if (!range.on) return 0;
    _running = true;
    _again = false;
    var count = 0;
    try {
      while (!_stopped) {
        final wait = await pace();
        if (wait == null || _stopped) break;
        final result = await _prefetch(since: range.since(_now()), max: batch);
        count += result.fetched;
        _fetched += result.fetched;
        if (result.fetched > 0) notifyListeners();
        if (result.fetched == 0 || result.left == 0) break;
        await Future<void>.delayed(wait);
      }
    } on Object catch (e) {
      // Tried again after the next sync.
      debugPrint('offline mail: ${e.runtimeType}');
    } finally {
      _running = false;
      if (!_stopped) {
        notifyListeners();
        if (_again) request();
      }
    }
    return count;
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
