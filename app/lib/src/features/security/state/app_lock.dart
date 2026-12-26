// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:local_auth/local_auth.dart';
import 'package:mail_store/mail_store.dart';

import '../../../services/secret_store.dart';
import 'pin_hasher.dart';

/// How long the app may be left before it locks.
enum LockTimeout {
  immediately(Duration.zero, 'Immediately'),
  oneMinute(Duration(minutes: 1), 'After 1 minute'),
  fiveMinutes(Duration(minutes: 5), 'After 5 minutes'),
  fifteenMinutes(Duration(minutes: 15), 'After 15 minutes');

  const LockTimeout(this.duration, this.label);

  final Duration duration;
  final String label;
}

/// The system's own way to confirm the user: fingerprint or face on
/// Android, Windows Hello on Windows. Only ever answers yes or no.
abstract interface class Biometrics {
  /// Whether the device can confirm the user this way right now.
  Future<bool> isAvailable();

  /// Asks the system to confirm the user; true if it did.
  Future<bool> authenticate(String reason);

  /// What to call it ("fingerprint or face", "Windows Hello").
  String get name;
}

/// [Biometrics] through the `local_auth` plugin. Linux has none.
final class SystemBiometrics implements Biometrics {
  SystemBiometrics() : _auth = LocalAuthentication();

  final LocalAuthentication _auth;

  @override
  String get name =>
      Platform.isWindows ? 'Windows Hello' : 'fingerprint or face';

  @override
  Future<bool> isAvailable() async {
    if (!(Platform.isAndroid || Platform.isWindows)) return false;
    try {
      return await _auth.isDeviceSupported() &&
          (Platform.isWindows || await _auth.canCheckBiometrics);
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<bool> authenticate(String reason) async {
    try {
      return await _auth.authenticate(
        localizedReason: reason,
        // Android: the fingerprint or face only, not the device PIN (the
        // app has its own). Windows Hello decides its own methods.
        biometricOnly: Platform.isAndroid,
      );
    } on PlatformException {
      return false;
    } on LocalAuthException {
      return false;
    }
  }
}

/// The result of a PIN attempt.
sealed class UnlockResult {
  const UnlockResult();
}

final class Unlocked extends UnlockResult {
  const Unlocked();
}

/// Wrong PIN; [wait] is how long until the next try is allowed (zero if
/// at once).
final class WrongPin extends UnlockResult {
  const WrongPin(this.wait);

  final Duration wait;
}

/// Too many wrong tries: no attempt was made.
final class MustWait extends UnlockResult {
  const MustWait(this.wait);

  final Duration wait;
}

/// The app lock: a PIN (and optionally the system's biometrics) between
/// the user's mail and anyone else holding the device.
///
/// It is a gate, not encryption: background sync and notifications keep
/// working while locked (mail is already encrypted at rest with a key in
/// the system keychain). The PIN's hash lives in the keychain; settings
/// and the count of wrong tries in the encrypted store, so restarting the
/// app does not reset the wait after too many wrong PINs.
///
/// The wait is measured on the device's uptime where there is one
/// (Android's `elapsedRealtime`, which keeps counting while the phone
/// sleeps and which nobody can set), so moving the date forward does not
/// shorten it. After a restart the uptime starts over, and so does the
/// wait: a restart never makes it shorter. Where no uptime is available
/// (desktops), the wall clock is used; a date set back then costs one more
/// full wait with the app open, not the whole time it was set back by.
///
/// The time away is measured on both: the app locks when either says it
/// was long enough, or when the date was set back to before it was left.
final class AppLock with WidgetsBindingObserver {
  AppLock(
    this._store,
    this._secrets, {
    Biometrics? biometrics,
    DateTime Function()? now,
    Future<int?> Function()? elapsedMillis,
    Duration Function()? running,
    bool? desktop,
    this.pinRounds = PinHasher.iterations,
  }) : biometrics = biometrics ?? SystemBiometrics(),
       _now = now ?? DateTime.now,
       _elapsed = elapsedMillis ?? _systemElapsedMillis,
       _running = running ?? (() => _stopwatch.elapsed),
       _desktop = desktop ?? (Platform.isLinux || Platform.isWindows);

  final MailStore _store;
  final SecretStore _secrets;
  final Biometrics biometrics;
  final DateTime Function() _now;

  /// Milliseconds since the device started, or null where the platform
  /// has no such clock.
  final Future<int?> Function() _elapsed;

  /// Time this process has been running, whatever the date does.
  final Duration Function() _running;
  static final _stopwatch = Stopwatch()..start();
  final bool _desktop;

  /// PBKDF2 rounds for new PINs (lower only in tests).
  final int pinRounds;

  /// The keychain entry with the PIN's hash.
  static const pinKey = 'app-lock-pin';

  static const enabledSetting = BoolSetting('lock.enabled');
  static const timeoutSetting = EnumSetting(
    'lock.timeout',
    LockTimeout.values,
    fallback: LockTimeout.oneMinute,
  );
  static const biometricsSetting = BoolSetting('lock.biometrics');

  /// Wrong PINs in a row.
  static const failuresSetting = IntSetting('lock.failures');

  /// When the wait ends, as a wall-clock time (for showing a countdown,
  /// and the only measure where there is no uptime clock).
  static const untilSetting = DateTimeSetting('lock.until');

  /// When the wait ends and when it was set, in device uptime
  /// (milliseconds).
  static const untilElapsedSetting = IntSetting('lock.untilElapsed');
  static const elapsedAtSetting = IntSetting('lock.elapsedAt');

  /// The length of the current wait (milliseconds), to start it over
  /// after a restart.
  static const waitSetting = IntSetting('lock.wait');

  /// Shortest and longest PIN.
  static const minLength = 4;
  static const maxLength = 16;

  /// Wrong PINs allowed before waits start.
  static const freeTries = 5;

  /// Whether the mail must be hidden behind the lock screen.
  final locked = ValueNotifier<bool>(false);

  /// Whether the lock is turned on (for widgets that offer "Lock now").
  final isOn = ValueNotifier<bool>(false);

  /// Whether the app is in the background (or, on phones, being
  /// switched): its content is covered so the app switcher shows nothing.
  final covered = ValueNotifier<bool>(false);

  /// When the app was left, by the wall clock and by the uptime.
  DateTime? _leftAt;
  Future<int?>? _leftElapsed;

  /// When the date was found set back during the current wait, by
  /// [_running]. Not stored: a restart serves the wait from the start.
  Duration? _setBackAt;

  /// Whether there is an uptime clock, as found by [start].
  bool _hasUptime = false;
  AppLifecycleState? _state;
  bool _observing = false;

  /// Set by [dispose]: the store may close at any moment after.
  bool _disposed = false;

  /// The Android side (see MainActivity.kt).
  static const _android = MethodChannel('citusmail/background');

  /// Android's `SystemClock.elapsedRealtime()`; null elsewhere, or off a
  /// device (tests).
  static Future<int?> _systemElapsedMillis() async {
    if (!Platform.isAndroid) return null;
    try {
      return await _android.invokeMethod<int>('elapsedRealtime');
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// Hides the app from the app switcher's pictures while the lock is on.
  Future<void> _applyPrivacy() async {
    if (!Platform.isAndroid) return;
    try {
      await _android.invokeMethod<void>('setPrivate', enabled);
    } on MissingPluginException {
      // Not on a device (tests).
    } on PlatformException {
      // Older Android: the cover shown while in the background remains.
    }
  }

  /// Whether the lock is on, readable without an [AppLock] (the
  /// background isolate uses it to hide notification content).
  static bool isEnabledIn(MailStore store) =>
      enabledSetting.read(store.settings);

  bool get enabled => isEnabledIn(_store);

  LockTimeout get timeout => timeoutSetting.read(_store.settings);
  set timeout(LockTimeout value) =>
      timeoutSetting.write(_store.settings, value);

  bool get useBiometrics => biometricsSetting.read(_store.settings);
  set useBiometrics(bool on) => biometricsSetting.write(_store.settings, on);

  /// Starts watching the app's lifecycle; locks at once if the lock is on.
  Future<void> start() async {
    if (enabled && PinHash.decode(await _secrets.read(pinKey)) == null) {
      // The keychain lost the PIN: without it nobody could unlock.
      enabledSetting.write(_store.settings, false);
    }
    locked.value = enabled;
    isOn.value = enabled;
    _hasUptime = await _elapsed() != null;
    // Corrects the countdown if the date changed while the app was closed.
    if (enabled) await currentWait();
    await _applyPrivacy();
    if (!_observing) {
      WidgetsBinding.instance.addObserver(this);
      _observing = true;
    }
  }

  /// Stops watching the lifecycle. The notifiers are left to the garbage
  /// collector: the lock gate may still be listening during this frame.
  void dispose() {
    if (_observing) WidgetsBinding.instance.removeObserver(this);
    _observing = false;
    _disposed = true;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) =>
      lifecycleChanged(state);

  /// Reacts to the app leaving or coming back (public for tests).
  void lifecycleChanged(AppLifecycleState state) {
    _state = state;
    if (!enabled) {
      covered.value = false;
      return;
    }
    switch (state) {
      case AppLifecycleState.resumed:
        _returned();
        // Corrects the countdown if the date changed while away.
        unawaited(currentWait());
      case AppLifecycleState.inactive:
        // On desktops this only means another window has the focus.
        if (!_desktop) covered.value = true;
      case AppLifecycleState.hidden || AppLifecycleState.paused:
        if (_leftAt == null) {
          _leftAt = _now();
          _leftElapsed = _hasUptime ? _elapsed() : null;
        }
        covered.value = true;
        if (timeout == LockTimeout.immediately) locked.value = true;
      case AppLifecycleState.detached:
        break;
    }
  }

  /// Locks if the app was away too long, and uncovers it once that is
  /// known: at once by the date, else when the uptime answers.
  void _returned() {
    final left = _leftAt;
    if (left != null) {
      final now = _now();
      if (now.isBefore(left) || !now.isBefore(left.add(timeout.duration))) {
        locked.value = true;
      }
      final leftElapsed = _leftElapsed;
      if (leftElapsed != null && !locked.value) {
        unawaited(_judgeByUptime(leftElapsed));
        return;
      }
    }
    _uncover();
  }

  Future<void> _judgeByUptime(Future<int?> leftElapsed) async {
    final then = await leftElapsed;
    final now = await _elapsed();
    // Left again, or already judged: the next return decides.
    if (_state != AppLifecycleState.resumed || leftElapsed != _leftElapsed) {
      return;
    }
    // Turned off meanwhile: no PIN is left to open it with.
    if (enabled &&
        (then == null ||
            now == null ||
            now - then >= timeout.duration.inMilliseconds)) {
      locked.value = true;
    }
    _uncover();
  }

  void _uncover() {
    _leftAt = null;
    _leftElapsed = null;
    covered.value = false;
  }

  /// Locks now (the "Lock" button).
  void lockNow() {
    if (enabled) locked.value = true;
  }

  // --------------------------------------------------------------- PIN

  /// Whether [pin] can be a PIN: digits only, [minLength] to [maxLength].
  static bool isValidPin(String pin) =>
      RegExp('^[0-9]{$minLength,$maxLength}\$').hasMatch(pin);

  /// Turns the lock on with [pin] (or changes the PIN).
  Future<void> setPin(String pin) async {
    if (!isValidPin(pin)) throw ArgumentError.value('***', 'pin', 'not a PIN');
    final hash = await PinHasher.hash(pin, rounds: pinRounds);
    await _secrets.write(pinKey, hash.encode());
    enabledSetting.write(_store.settings, true);
    isOn.value = true;
    _resetFailures();
    await _applyPrivacy();
  }

  /// Turns the lock off, if [pin] is right.
  Future<UnlockResult> disable(String pin) async {
    final result = await _check(pin);
    if (result is Unlocked) {
      enabledSetting.write(_store.settings, false);
      isOn.value = false;
      await _secrets.delete(pinKey);
      locked.value = false;
      covered.value = false;
      await _applyPrivacy();
    }
    return result;
  }

  /// Unlocks with the PIN.
  Future<UnlockResult> unlock(String pin) async {
    final result = await _check(pin);
    if (result is Unlocked) locked.value = false;
    return result;
  }

  /// Checks [pin] (for unlocking, or before changing settings), counting
  /// wrong tries.
  Future<UnlockResult> verify(String pin) => _check(pin);

  /// Unlocks with the system's biometrics, if turned on and available.
  Future<bool> unlockWithBiometrics(String reason) async {
    if (!useBiometrics || await currentWait() > Duration.zero) return false;
    if (!await biometrics.isAvailable()) return false;
    if (!await biometrics.authenticate(reason)) return false;
    _resetFailures();
    locked.value = false;
    return true;
  }

  /// How long until another PIN may be tried, by the wall clock: what the
  /// lock screen counts down. The gate itself asks [currentWait], which
  /// prefers the device's uptime and corrects this value from it.
  ///
  /// More left than the whole wait means the date was set back: the wait
  /// is then served once more in full, on a clock nobody can set.
  /// The first read that finds this starts that clock ([_setBackAt]).
  Duration get waitRemaining {
    final until = untilSetting.read(_store.settings);
    if (until == null) return Duration.zero;
    final left = until.difference(_now().toUtc());
    if (left.isNegative) return Duration.zero;
    final wait = Duration(milliseconds: waitSetting.read(_store.settings));
    // Older versions stored no length.
    if (wait <= Duration.zero) return left;
    if (left > wait) _setBackAt ??= _running();
    final setBackAt = _setBackAt;
    if (setBackAt == null) return left;
    final unserved = wait - (_running() - setBackAt);
    if (unserved.isNegative) return Duration.zero;
    return unserved < left ? unserved : left;
  }

  /// How long until another PIN may be tried, measured on the device's
  /// uptime where there is one (so a changed date does not count), else
  /// by the wall clock.
  Future<Duration> currentWait() async {
    final byClock = waitRemaining;
    final elapsed = await _elapsed();
    // Closed meanwhile ("Forgot PIN"): leave the store, allow no try.
    if (_disposed) {
      return byClock > Duration.zero ? byClock : const Duration(seconds: 1);
    }
    final untilElapsed = untilElapsedSetting.readOrNull(_store.settings);
    final elapsedAt = elapsedAtSetting.readOrNull(_store.settings);
    if (elapsed == null || untilElapsed == null || elapsedAt == null) {
      return byClock;
    }
    if (elapsed < elapsedAt) {
      // The device restarted since the wait was set: its uptime started
      // over, and the wait starts over too, so a restart never shortens it.
      final wait = Duration(milliseconds: waitSetting.read(_store.settings));
      _startWait(wait, elapsed);
      return wait;
    }
    final left = Duration(milliseconds: untilElapsed - elapsed);
    if (left <= Duration.zero) {
      // The date may still say otherwise.
      untilSetting.clear(_store.settings);
      return Duration.zero;
    }
    // The date was changed: keep the countdown shown in step with the real
    // wait. Not for less than a second (the lock screen asks every second),
    // unless no wait would be shown at all.
    if (byClock == Duration.zero ||
        (left - byClock).abs() >= const Duration(seconds: 1)) {
      untilSetting.write(_store.settings, _now().toUtc().add(left));
    }
    return left;
  }

  Future<UnlockResult> _check(String pin) async {
    final wait = await currentWait();
    if (wait > Duration.zero) return MustWait(wait);
    final stored = PinHash.decode(await _secrets.read(pinKey));
    if (stored != null && await PinHasher.verify(pin, stored)) {
      _resetFailures();
      return const Unlocked();
    }
    final failures = failuresSetting.read(_store.settings) + 1;
    failuresSetting.write(_store.settings, failures);
    final delay = delayAfter(failures);
    if (delay > Duration.zero) _startWait(delay, await _elapsed());
    return WrongPin(delay);
  }

  /// Starts a wait of [delay] from now, in uptime too when [elapsed] (the
  /// device's uptime now) is known.
  void _startWait(Duration delay, int? elapsed) {
    final settings = _store.settings;
    _setBackAt = null;
    untilSetting.write(settings, _now().toUtc().add(delay));
    waitSetting.write(settings, delay.inMilliseconds);
    if (elapsed == null) {
      untilElapsedSetting.clear(settings);
      elapsedAtSetting.clear(settings);
    } else {
      untilElapsedSetting.write(settings, elapsed + delay.inMilliseconds);
      elapsedAtSetting.write(settings, elapsed);
    }
  }

  /// The wait after [failures] wrong PINs in a row: none for the first
  /// [freeTries], then 30 seconds, 1, 5 and 15 minutes, then an hour.
  static Duration delayAfter(int failures) => switch (failures - freeTries) {
    < 0 => Duration.zero,
    0 => const Duration(seconds: 30),
    1 => const Duration(minutes: 1),
    2 => const Duration(minutes: 5),
    3 => const Duration(minutes: 15),
    _ => const Duration(hours: 1),
  };

  void _resetFailures() {
    for (final setting in <Setting<Object?>>[
      failuresSetting,
      untilSetting,
      untilElapsedSetting,
      elapsedAtSetting,
      waitSetting,
    ]) {
      setting.clear(_store.settings);
    }
  }
}
