// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:io';

import 'package:citusmail/src/features/security/state/app_lock.dart';
import 'package:citusmail/src/features/security/state/pin_hasher.dart';
import 'package:citusmail/src/services/link_safety.dart';
import 'package:citusmail/src/services/secret_store.dart';
import 'package:citusmail/src/services/virus_total_checks.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_oauth/mail_oauth.dart';

import 'support/test_app.dart';

final class _FakeBiometrics implements Biometrics {
  bool available = true;
  bool answer = true;
  int asked = 0;

  @override
  String get name => 'fingerprint';

  @override
  Future<bool> isAvailable() async => available;

  @override
  Future<bool> authenticate(String reason) async {
    asked++;
    return answer;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late TestApp app;
  late DateTime now;
  // The device's uptime, as Android reports it; null for a desktop.
  int? uptime;
  // What the app's own stopwatch says.
  late Duration running;
  late _FakeBiometrics biometrics;
  late AppLock lock;

  /// Real time going by, which every clock counts.
  void pass(Duration time) {
    now = now.add(time);
    running += time;
    if (uptime case final before?) uptime = before + time.inMilliseconds;
  }

  AppLock newLock({bool desktop = false}) => AppLock(
    app.store,
    app.services.secrets,
    biometrics: biometrics,
    now: () => now,
    elapsedMillis: () async => uptime,
    running: () => running,
    desktop: desktop,
    pinRounds: 1000,
  );

  /// Turns the lock on and starts the first wait (30 seconds).
  Future<void> useUpTries() async {
    await lock.setPin('482910');
    await lock.start();
    for (var i = 0; i < AppLock.freeTries; i++) {
      await lock.unlock('000000');
    }
  }

  /// The app closed and opened again.
  Future<void> restart({bool desktop = false}) async {
    lock.dispose();
    lock = newLock(desktop: desktop);
    await lock.start();
  }

  setUp(() async {
    app = await TestApp.create();
    now = DateTime.utc(2026, 10, 23, 12);
    uptime = null;
    running = const Duration(minutes: 3);
    biometrics = _FakeBiometrics();
    lock = newLock();
  });

  tearDown(() async {
    lock.dispose();
    await app.dispose();
  });

  test('off by default; a PIN turns it on and locks at start', () async {
    await lock.start();
    expect(lock.enabled, isFalse);
    expect(lock.locked.value, isFalse);

    await lock.setPin('482910');
    expect(lock.enabled, isTrue);
    expect(lock.isOn.value, isTrue);
    expect(lock.timeout, LockTimeout.oneMinute, reason: 'the default');
    final stored = await app.services.secrets.read(AppLock.pinKey);
    expect(stored, startsWith('pbkdf2-sha256\$'));
    expect(stored, isNot(contains('482910')));

    final restarted = newLock();
    await restarted.start();
    expect(restarted.locked.value, isTrue);
    restarted.dispose();
  });

  test('PINs are 4 to 16 digits', () async {
    for (final pin in ['123', 'abcd', '12 34', '1' * 17, '']) {
      expect(AppLock.isValidPin(pin), isFalse, reason: pin);
      expect(() => lock.setPin(pin), throwsArgumentError);
    }
    expect(AppLock.isValidPin('1234'), isTrue);
    expect(AppLock.isValidPin('1' * 16), isTrue);
  });

  test(
    'right PIN unlocks; wrong PINs bring growing waits that persist',
    () async {
      await lock.setPin('482910');
      await lock.start();
      for (var i = 1; i < AppLock.freeTries; i++) {
        expect(await lock.unlock('000000'), isA<WrongPin>());
        expect(lock.waitRemaining, Duration.zero);
      }
      final fifth = await lock.unlock('000000');
      expect((fifth as WrongPin).wait, const Duration(seconds: 30));
      // Even the right PIN must wait now, and a restart doesn't help.
      expect(await lock.unlock('482910'), isA<MustWait>());
      expect(newLock().waitRemaining, const Duration(seconds: 30));
      expect(lock.locked.value, isTrue);

      now = now.add(const Duration(seconds: 31));
      expect(
        (await lock.unlock('111111') as WrongPin).wait,
        const Duration(minutes: 1),
      );
      now = now.add(const Duration(minutes: 2));
      expect(await lock.unlock('482910'), isA<Unlocked>());
      expect(lock.locked.value, isFalse);
      expect(lock.waitRemaining, Duration.zero);
      // The count starts over after a success.
      expect((await lock.verify('000000') as WrongPin).wait, Duration.zero);
    },
  );

  test('the wait follows the device\'s uptime, not the date', () async {
    uptime = 5 * 60 * 1000;
    await lock.setPin('482910');
    await lock.start();
    for (var i = 0; i < AppLock.freeTries; i++) {
      await lock.unlock('000000');
    }
    expect(await lock.currentWait(), const Duration(seconds: 30));

    // Setting the date a day ahead clears nothing.
    now = now.add(const Duration(days: 1));
    expect(await lock.unlock('482910'), isA<MustWait>());
    expect(await lock.currentWait(), const Duration(seconds: 30));
    expect(
      lock.waitRemaining,
      const Duration(seconds: 30),
      reason: 'the countdown shown follows the real wait',
    );
    // Nor does setting it back.
    now = now.subtract(const Duration(days: 2));
    expect(await lock.unlock('482910'), isA<MustWait>());
    expect(newLock().waitRemaining, const Duration(seconds: 30));

    // Only the device's own uptime counts.
    uptime = uptime! + 31 * 1000;
    expect(await lock.unlock('482910'), isA<Unlocked>());
    expect(await lock.currentWait(), Duration.zero);
  });

  test('a refused try always shows a wait, however short', () async {
    uptime = 1000 * 1000;
    await useUpTries();
    pass(const Duration(milliseconds: 29500));
    // The date runs half a second ahead: by it, the wait is over.
    now = now.add(const Duration(milliseconds: 500));
    expect(await lock.unlock('482910'), isA<MustWait>());
    expect(lock.waitRemaining, const Duration(milliseconds: 500));
  });

  test('a restart starts the wait over instead of ending it', () async {
    uptime = 60 * 60 * 1000;
    await lock.setPin('482910');
    await lock.start();
    for (var i = 0; i < AppLock.freeTries; i++) {
      await lock.unlock('000000');
    }
    // Rebooted: the uptime is small again, and the date was set ahead.
    uptime = 20 * 1000;
    now = now.add(const Duration(hours: 2));
    final restarted = newLock();
    await restarted.start();
    expect(
      (await restarted.unlock('482910') as MustWait).wait,
      const Duration(seconds: 30),
    );
    uptime = uptime! + 31 * 1000;
    expect(await restarted.unlock('482910'), isA<Unlocked>());
    restarted.dispose();
  });

  test('biometrics wait on the uptime too', () async {
    uptime = 1000;
    await lock.setPin('482910');
    lock.useBiometrics = true;
    await lock.start();
    for (var i = 0; i < AppLock.freeTries; i++) {
      await lock.unlock('000000');
    }
    now = now.add(const Duration(hours: 1));
    expect(await lock.unlockWithBiometrics('x'), isFalse);
    expect(biometrics.asked, 0);
    uptime = 40 * 1000;
    expect(await lock.unlockWithBiometrics('x'), isTrue);
  });

  group('a clock that was ahead during the wrong PINs, then corrected:', () {
    final real = DateTime.utc(2026, 12, 27);
    setUp(() => now = DateTime.utc(2030));

    test('Android, app restarted after the wait: no wait is shown', () async {
      uptime = 1000 * 1000;
      await useUpTries();
      pass(const Duration(hours: 5));
      now = real;
      await restart();
      expect(lock.waitRemaining, Duration.zero);
      expect(await lock.unlock('482910'), isA<Unlocked>());
    });

    test('Android, app restarted during the wait: the rest is shown', () async {
      uptime = 1000 * 1000;
      await useUpTries();
      pass(const Duration(seconds: 10));
      now = real;
      await restart();
      expect(lock.waitRemaining, const Duration(seconds: 20));
      expect(await lock.unlock('482910'), isA<MustWait>());
    });

    test('Android, back from the settings: no wait is shown', () async {
      uptime = 1000 * 1000;
      await useUpTries();
      lock.lifecycleChanged(AppLifecycleState.hidden);
      pass(const Duration(minutes: 2));
      now = real;
      lock.lifecycleChanged(AppLifecycleState.resumed);
      await pumpEventQueue();
      expect(lock.waitRemaining, Duration.zero);
      expect(lock.locked.value, isTrue);
    });

    test('desktop: one full wait, then the PIN works', () async {
      lock = newLock(desktop: true);
      await useUpTries();
      now = real;
      await restart(desktop: true);
      expect(lock.waitRemaining, const Duration(seconds: 30));
      pass(const Duration(seconds: 29));
      expect(
        (await lock.unlock('482910') as MustWait).wait,
        const Duration(seconds: 1),
      );
      pass(const Duration(seconds: 1));
      expect(lock.waitRemaining, Duration.zero);
      expect(await lock.unlock('482910'), isA<Unlocked>());
    });

    test('desktop: the next wrong PIN brings the next full wait', () async {
      lock = newLock(desktop: true);
      await useUpTries();
      now = real;
      expect(lock.waitRemaining, const Duration(seconds: 30));
      pass(const Duration(seconds: 30));
      expect(
        (await lock.unlock('000000') as WrongPin).wait,
        const Duration(minutes: 1),
      );
      pass(const Duration(seconds: 59));
      expect(await lock.unlock('482910'), isA<MustWait>());
      // Set back again: one minute from here, not from the first time.
      now = now.subtract(const Duration(days: 1));
      expect(lock.waitRemaining, const Duration(minutes: 1));
    });

    test('a wait stored without its length is left as it was', () async {
      lock = newLock(desktop: true);
      await useUpTries();
      AppLock.waitSetting.clear(app.store.settings);
      now = DateTime.utc(2029, 12, 31);
      expect(lock.waitRemaining, const Duration(days: 1, seconds: 30));
    });
  });

  group('moving the date back and forth with restarts gains nothing:', () {
    test('Android', () async {
      uptime = 1000 * 1000;
      await useUpTries();
      for (var second = 0; second < 30; second++) {
        final days = Duration(days: second.isEven ? 400 : 1);
        now = second % 4 < 2 ? now.add(days) : now.subtract(days);
        await restart();
        expect(
          (await lock.unlock('482910') as MustWait).wait,
          Duration(seconds: 30 - second),
        );
        pass(const Duration(seconds: 1));
      }
      expect(await lock.unlock('482910'), isA<Unlocked>());
    });

    test('desktop, set back and then to the real date again', () async {
      lock = newLock(desktop: true);
      await useUpTries();
      for (var second = 0; second < 30; second++) {
        now = now.subtract(const Duration(days: 1));
        await restart(desktop: true);
        expect(await lock.unlock('482910'), isA<MustWait>());
        now = now.add(const Duration(days: 1));
        await restart(desktop: true);
        expect(
          (await lock.unlock('482910') as MustWait).wait,
          Duration(seconds: 30 - second),
        );
        pass(const Duration(seconds: 1));
      }
      expect(await lock.unlock('482910'), isA<Unlocked>());
    });

    test('desktop, left set back: each restart serves it all again', () async {
      lock = newLock(desktop: true);
      await useUpTries();
      now = now.subtract(const Duration(days: 1));
      for (var i = 0; i < 3; i++) {
        await restart(desktop: true);
        pass(const Duration(seconds: 29));
        expect(await lock.unlock('482910'), isA<MustWait>());
      }
    });
  });

  test('"Forgot PIN" while the resume still asks for the uptime', () async {
    uptime = 1000;
    Completer<int?>? held;
    final closing = AppLock(
      app.store,
      app.services.secrets,
      now: () => now,
      elapsedMillis: () => held?.future ?? Future.value(uptime),
      desktop: false,
      pinRounds: 1000,
    );
    await closing.setPin('482910');
    await closing.start();
    for (var i = 0; i < AppLock.freeTries; i++) {
      await closing.unlock('000000');
    }

    final answer = held = Completer<int?>();
    closing.lifecycleChanged(AppLifecycleState.resumed);
    closing.dispose();
    app.store.close();
    answer.complete(uptime);
    // An uncaught error from the resume would fail the test here.
    await pumpEventQueue();
  });

  test('the waits grow to an hour', () {
    expect(
      [for (var f = 1; f <= 10; f++) AppLock.delayAfter(f).inSeconds],
      [0, 0, 0, 0, 30, 60, 300, 900, 3600, 3600],
    );
  });

  test('locks after leaving for the chosen time', () async {
    await lock.setPin('482910');
    await lock.start();
    await lock.unlock('482910');

    lock.lifecycleChanged(AppLifecycleState.paused);
    expect(lock.covered.value, isTrue, reason: 'hidden from the app switcher');
    now = now.add(const Duration(seconds: 30));
    lock.lifecycleChanged(AppLifecycleState.resumed);
    expect(lock.locked.value, isFalse, reason: 'back within a minute');
    expect(lock.covered.value, isFalse);

    lock.lifecycleChanged(AppLifecycleState.hidden);
    now = now.add(const Duration(seconds: 61));
    lock.lifecycleChanged(AppLifecycleState.resumed);
    expect(lock.locked.value, isTrue);

    await lock.unlock('482910');
    lock.timeout = LockTimeout.immediately;
    lock.lifecycleChanged(AppLifecycleState.hidden);
    expect(lock.locked.value, isTrue, reason: 'locked before leaving');
  });

  test('setting the date back locks', () async {
    await lock.setPin('482910');
    await lock.start();
    await lock.unlock('482910');

    lock.lifecycleChanged(AppLifecycleState.paused);
    now = now.subtract(const Duration(seconds: 1));
    lock.lifecycleChanged(AppLifecycleState.resumed);
    expect(lock.locked.value, isTrue);
  });

  test('the time away follows the uptime, not the date', () async {
    uptime = 1000;
    await lock.setPin('482910');
    await lock.start();
    await lock.unlock('482910');

    lock.lifecycleChanged(AppLifecycleState.paused);
    await pumpEventQueue();
    uptime = uptime! + 59 * 1000;
    lock.lifecycleChanged(AppLifecycleState.resumed);
    expect(lock.covered.value, isTrue, reason: 'until the uptime answers');
    await pumpEventQueue();
    expect(lock.covered.value, isFalse);
    expect(lock.locked.value, isFalse, reason: 'back within a minute');

    // Hours later, with the date set back to just after leaving.
    lock.lifecycleChanged(AppLifecycleState.paused);
    await pumpEventQueue();
    uptime = uptime! + 3 * 60 * 60 * 1000;
    now = now.add(const Duration(seconds: 10));
    lock.lifecycleChanged(AppLifecycleState.resumed);
    // Gone again before the answer: still covered, still judged later.
    lock.lifecycleChanged(AppLifecycleState.inactive);
    await pumpEventQueue();
    expect(lock.covered.value, isTrue);
    lock.lifecycleChanged(AppLifecycleState.resumed);
    expect(lock.covered.value, isTrue);
    await pumpEventQueue();
    expect(lock.locked.value, isTrue);
    expect(lock.covered.value, isFalse);
  });

  test('on desktops, another window taking the focus covers nothing', () async {
    lock.lifecycleChanged(AppLifecycleState.inactive);
    expect(lock.covered.value, isFalse, reason: 'the lock is off');

    await lock.setPin('482910');
    lock.lifecycleChanged(AppLifecycleState.inactive);
    expect(lock.covered.value, isTrue, reason: 'phones: the app switcher');

    // Same settings (one store), but a desktop.
    final desktop = newLock(desktop: true);
    desktop.lifecycleChanged(AppLifecycleState.inactive);
    expect(desktop.covered.value, isFalse);
    desktop.lifecycleChanged(AppLifecycleState.hidden);
    expect(desktop.covered.value, isTrue, reason: 'minimised');
    desktop.dispose();
  });

  test('biometrics unlock only when turned on and allowed', () async {
    await lock.setPin('482910');
    await lock.start();
    expect(await lock.unlockWithBiometrics('Unlock'), isFalse, reason: 'off');
    expect(biometrics.asked, 0);

    lock.useBiometrics = true;
    biometrics.answer = false;
    expect(await lock.unlockWithBiometrics('Unlock'), isFalse);
    expect(lock.locked.value, isTrue);
    biometrics.answer = true;
    expect(await lock.unlockWithBiometrics('Unlock'), isTrue);
    expect(lock.locked.value, isFalse);

    // Not during a wait for wrong PINs.
    lock.lockNow();
    for (var i = 0; i < AppLock.freeTries; i++) {
      await lock.unlock('000000');
    }
    final before = biometrics.asked;
    expect(await lock.unlockWithBiometrics('Unlock'), isFalse);
    expect(biometrics.asked, before);
  });

  test('turning it off needs the PIN and removes it', () async {
    await lock.setPin('482910');
    expect(await lock.disable('000000'), isA<WrongPin>());
    expect(lock.enabled, isTrue);
    expect(await lock.disable('482910'), isA<Unlocked>());
    expect(lock.enabled, isFalse);
    expect(await app.services.secrets.read(AppLock.pinKey), isNull);
  });

  test('turned off while a return still asks for the uptime', () async {
    uptime = 1000;
    Completer<int?>? held;
    final leaving = AppLock(
      app.store,
      app.services.secrets,
      now: () => now,
      elapsedMillis: () => held?.future ?? Future.value(uptime),
      desktop: false,
      pinRounds: 1000,
    );
    addTearDown(leaving.dispose);
    await leaving.setPin('482910');
    await leaving.start();
    await leaving.unlock('482910');

    leaving.lifecycleChanged(AppLifecycleState.hidden);
    await pumpEventQueue();
    // Past the timeout by the uptime only.
    uptime = uptime! + const Duration(minutes: 5).inMilliseconds;
    final off = leaving.disable('482910');
    final answer = held = Completer<int?>();
    leaving.lifecycleChanged(AppLifecycleState.resumed);
    expect(leaving.covered.value, isTrue, reason: 'still on, being judged');
    expect(await off, isA<Unlocked>());
    answer.complete(uptime);
    await pumpEventQueue();

    expect(leaving.enabled, isFalse);
    expect(leaving.locked.value, isFalse, reason: 'no PIN could open it');
    expect(leaving.covered.value, isFalse);
  });

  test('a lock whose PIN the keychain lost turns itself off', () async {
    await lock.setPin('482910');
    await app.services.secrets.delete(AppLock.pinKey);
    final restarted = newLock();
    await restarted.start();
    expect(restarted.enabled, isFalse);
    expect(restarted.locked.value, isFalse);
    restarted.dispose();
  });

  test('"Forgot PIN" removes accounts, passwords, mail and the PIN', () async {
    final services = app.services;
    final account = services.store.accounts.all().single;
    await services.secrets.write(account.keychainKey, 'secret');
    await services.lock.setPin('482910');
    await services.deviceSync.start();
    final registration = OAuthRegistration('my-client');
    final clients = OwnOAuthClients(services.secrets);
    await services.secrets.write(VirusTotalChecks.keychainKey, 'vt-key');
    await services.secrets.write(LinkSafety.keychainKey, 'sb-key');
    for (final provider in OAuthProvider.all) {
      await clients.save(provider.id, registration);
    }
    final database = File('${app.directory.path}/mail.db');
    expect(database.existsSync(), isTrue);

    await services.resetEverything();
    expect(database.existsSync(), isFalse);
    expect(await services.secrets.read(account.keychainKey), isNull);
    expect(await services.secrets.read(AppLock.pinKey), isNull);
    expect(await services.secrets.read('database-key'), isNull);
    expect(await services.secrets.read('sync-code'), isNull);
    expect(await services.secrets.read(VirusTotalChecks.keychainKey), isNull);
    expect(await services.secrets.read(LinkSafety.keychainKey), isNull);
    for (final provider in OAuthProvider.all) {
      expect(await clients.read(provider.id), isNull, reason: provider.id);
    }
  });

  test('"Forgot PIN" stopped part-way never leaves mail unlocked', () async {
    final services = app.services;
    final secrets = services.secrets as MemorySecrets;
    await services.lock.setPin('482910');
    final database = File(app.path);
    final removed = <String>[];
    secrets.onDelete = (key) {
      removed.add(key);
      // Stopping here: the mail is gone, or the PIN still guards it.
      if (database.existsSync()) {
        expect(removed, isNot(contains(AppLock.pinKey)));
      }
    };
    await services.resetEverything();
    expect(removed, contains(AppLock.pinKey));
  });

  test('PIN hashing for real uses the full strength', () {
    expect(
      AppLock(app.store, app.services.secrets).pinRounds,
      PinHasher.iterations,
    );
  });
}
