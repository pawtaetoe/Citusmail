// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:citusmail/src/app/app.dart';
import 'package:citusmail/src/core/widgets/ui/focus_ring.dart';
import 'package:citusmail/src/features/security/state/app_lock.dart';
import 'package:citusmail/src/features/security/ui/lock_screen.dart';
import 'package:citusmail/src/features/settings/ui/settings_page.dart';
import 'package:citusmail/src/services/app_services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/test_app.dart';

void main() {
  late TestApp app;
  setUp(() async => app = await TestApp.create());
  tearDown(() => app.dispose());

  /// PIN hashing runs in another isolate: real time must pass.
  Future<void> until(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 60 && !done(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(done(), isTrue, reason: 'timed out waiting');
  }

  Future<void> showApp(
    WidgetTester tester, {
    Future<StartupResult> Function()? startup,
  }) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      CitusmailApp(startup: startup ?? () async => StartupReady(app.services)),
    );
    await tester.pump();
    await tester.pump();
  }

  Finder lockedTitle() => find.text('$appName is locked');

  /// Unmounts the app (its services are closed by tearDown).
  Future<void> closeApp(WidgetTester tester) =>
      tester.pumpWidget(const SizedBox.shrink());

  Future<void> enterPin(WidgetTester tester, String pin) async {
    await tester.enterText(find.widgetWithText(TextField, 'PIN'), pin);
    await tester.tap(find.text('Unlock'));
    await tester.pump();
  }

  testWidgets('the mail stays hidden until the right PIN', (tester) async {
    await tester.runAsync(() => app.services.lock.setPin('482910'));
    await tester.runAsync(app.services.lock.start);
    await showApp(tester);

    expect(lockedTitle(), findsOneWidget);
    expect(find.text('Hello there'), findsNothing);

    await enterPin(tester, '000000');
    await until(
      tester,
      () => find.text('Wrong PIN. Try again.').evaluate().isNotEmpty,
    );
    expect(find.text('Hello there'), findsNothing);

    await enterPin(tester, '482910');
    await until(tester, () => lockedTitle().evaluate().isEmpty);
    expect(find.text('Hello there'), findsOneWidget);
    // Rows get their keyboard ring from the app, above every page.
    expect(find.byType(CitusRowRing), findsOneWidget);

    // "Lock now" covers everything again, pages included.
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('App lock'), 200);
    expect(find.text('App lock'), findsOneWidget);
    app.services.lock.lockNow();
    await tester.pump();
    expect(lockedTitle(), findsOneWidget);
    expect(find.text('App lock'), findsNothing);
    await closeApp(tester);
  });

  testWidgets('too many wrong PINs: a visible wait', (tester) async {
    await tester.runAsync(() => app.services.lock.setPin('482910'));
    await tester.runAsync(app.services.lock.start);
    await showApp(tester);
    for (var i = 0; i < 5; i++) {
      await enterPin(tester, '000000');
      await until(
        tester,
        () =>
            find.widgetWithText(TextField, 'PIN').evaluate().isNotEmpty &&
            tester
                .widget<TextField>(find.widgetWithText(TextField, 'PIN'))
                .controller!
                .text
                .isEmpty,
      );
    }
    await until(
      tester,
      () => find.textContaining('Too many wrong PINs').evaluate().isNotEmpty,
    );
    expect(find.textContaining('Try again in 0:'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Unlock'))
          .onPressed,
      isNull,
    );
    await closeApp(tester);
  });

  testWidgets('a clock corrected after the wait leaves the PIN usable', (
    tester,
  ) async {
    var now = DateTime.utc(2030);
    var uptime = 1000 * 1000;
    AppLock newLock() => AppLock(
      app.store,
      app.services.secrets,
      now: () => now,
      elapsedMillis: () async => uptime,
      desktop: false,
      pinRounds: 1000,
    );
    final before = newLock();
    await tester.runAsync(() async {
      await before.setPin('482910');
      for (var i = 0; i < AppLock.freeTries; i++) {
        await before.unlock('000000');
      }
    });
    now = DateTime.utc(2026, 12, 27);
    uptime += const Duration(minutes: 1).inMilliseconds;
    final lock = newLock();
    addTearDown(lock.dispose);
    await tester.runAsync(lock.start);
    await tester.pumpWidget(
      MaterialApp(
        home: LockScreen(lock: lock, host: LockHost()),
      ),
    );

    expect(find.textContaining('Too many wrong PINs'), findsNothing);
    await enterPin(tester, '482910');
    await until(tester, () => !lock.locked.value);
    await closeApp(tester);
  });

  testWidgets('Android: a clock set forward while away still counts down', (
    tester,
  ) async {
    var now = DateTime.utc(2026, 12, 27);
    var uptime = 1000 * 1000;
    final lock = AppLock(
      app.store,
      app.services.secrets,
      now: () => now,
      elapsedMillis: () async => uptime,
      desktop: false,
      pinRounds: 1000,
    );
    addTearDown(lock.dispose);
    Future<void> pass(int seconds) async {
      for (var i = 0; i < seconds; i++) {
        now = now.add(const Duration(seconds: 1));
        uptime += 1000;
        await tester.pump(const Duration(seconds: 1));
      }
    }

    await tester.runAsync(() async {
      await lock.setPin('482910');
      await lock.start();
      for (var i = 0; i < AppLock.freeTries; i++) {
        await lock.unlock('000000');
      }
    });
    final host = LockHost()..attach(lock, reset: () async {});
    await tester.pumpWidget(
      MaterialApp(
        home: LockGate(host: host, child: const SizedBox()),
      ),
    );
    await pass(3);

    final binding = tester.binding;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    now = now.add(const Duration(days: 1));
    await pass(3);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(find.textContaining('Try again in 0:24'), findsOneWidget);
    await pass(24);

    expect(find.textContaining('Too many wrong PINs'), findsNothing);
    expect(tester.widget<TextField>(find.byType(TextField)).enabled, isTrue);
  });

  group('Android, the date changing on the open lock screen:', () {
    late DateTime now;
    late int uptime;
    late AppLock lock;
    // Holds the uptime's answers back while set.
    Completer<int?>? held;
    late int asked;

    setUp(() {
      now = DateTime.utc(2026, 12, 27);
      uptime = 1000 * 1000;
      held = null;
      asked = 0;
      lock = AppLock(
        app.store,
        app.services.secrets,
        now: () => now,
        elapsedMillis: () {
          asked++;
          return held?.future ?? Future.value(uptime);
        },
        desktop: false,
        pinRounds: 1000,
      );
    });
    tearDown(() => lock.dispose());

    Future<void> pass(WidgetTester tester, int seconds) async {
      for (var i = 0; i < seconds; i++) {
        now = now.add(const Duration(seconds: 1));
        uptime += 1000;
        await tester.pump(const Duration(seconds: 1));
      }
    }

    /// The lock screen at the start of the first wait (30 seconds).
    Future<void> showWait(WidgetTester tester) async {
      await tester.runAsync(() async {
        await lock.setPin('482910');
        await lock.start();
        for (var i = 0; i < AppLock.freeTries; i++) {
          await lock.unlock('000000');
        }
      });
      await tester.pumpWidget(
        MaterialApp(
          home: LockScreen(lock: lock, host: LockHost()),
        ),
      );
    }

    bool canType(WidgetTester tester) =>
        tester.widget<TextField>(find.byType(TextField)).enabled!;

    testWidgets('ahead on the return, then corrected', (tester) async {
      await showWait(tester);
      await pass(tester, 20);
      lock.lifecycleChanged(AppLifecycleState.hidden);
      now = now.add(const Duration(days: 1));
      lock.lifecycleChanged(AppLifecycleState.resumed);
      await tester.pump();

      now = now.subtract(const Duration(days: 1));
      await pass(tester, 1);
      await tester.pump();
      expect(find.textContaining('Try again in 0:09'), findsOneWidget);
      await pass(tester, 8);
      expect(canType(tester), isFalse);
      await pass(tester, 1);
      await tester.pump();
      expect(canType(tester), isTrue);
    });

    testWidgets('set ahead: the wait stays on the screen', (tester) async {
      await showWait(tester);
      await pass(tester, 5);
      now = now.add(const Duration(days: 1));
      await pass(tester, 1);
      await tester.pump();
      expect(find.textContaining('Try again in 0:24'), findsOneWidget);
    });

    testWidgets('a late uptime is asked for once, and not used after closing', (
      tester,
    ) async {
      await showWait(tester);
      asked = 0;
      final answer = held = Completer<int?>();
      await pass(tester, 5);
      expect(asked, 1);
      expect(find.textContaining('Try again in 0:25'), findsOneWidget);

      now = now.add(const Duration(days: 1));
      final until = AppLock.untilSetting.read(app.store.settings);
      await tester.pumpWidget(const SizedBox.shrink());
      lock.dispose();
      answer.complete(uptime);
      await tester.pump();
      expect(AppLock.untilSetting.read(app.store.settings), until);
    });
  });

  testWidgets('Forgot PIN: a clear warning, then everything stays covered', (
    tester,
  ) async {
    // The real wipe is tested in app_lock_test; here, what the user sees.
    final lock = app.services.lock;
    await tester.runAsync(() => lock.setPin('482910'));
    await tester.runAsync(lock.start);
    final host = LockHost();
    final resetting = Completer<void>();
    var resets = 0;
    host.attach(
      lock,
      reset: () {
        resets++;
        return resetting.future;
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => LockGate(host: host, child: child!),
        home: const Scaffold(body: Text('Secret mail')),
      ),
    );
    expect(find.text('Secret mail'), findsNothing);

    await tester.tap(find.text('Forgot PIN?'));
    await tester.pumpAndSettle();
    expect(find.textContaining('removes your accounts'), findsOneWidget);
    expect(
      find.textContaining(
        'Emails not sent yet, scheduled emails and drafts saved only on this '
        'device are lost.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(resets, 0);

    await tester.tap(find.text('Forgot PIN?'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reset'));
    await tester.pump();
    expect(resets, 1);
    expect(host.resetting, isTrue);
    expect(lockedTitle(), findsNothing);
    expect(find.text('Secret mail'), findsNothing, reason: 'still covered');
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    resetting.complete();
    host.clear(); // what a fresh start does when it finds no accounts
    await tester.pump();
    expect(find.text('Secret mail'), findsOneWidget);
  });

  testWidgets(
    'a failed reset shows the problem, not the pages under the lock',
    (tester) async {
      await tester.runAsync(() => app.services.lock.setPin('482910'));
      await tester.runAsync(app.services.lock.start);
      await showApp(tester);
      await enterPin(tester, '482910');
      await until(tester, () => lockedTitle().evaluate().isEmpty);
      await tester.tap(find.byTooltip('Settings'));
      await tester.pumpAndSettle();
      app.services.lock.lockNow();
      await tester.pump();

      (app.services.secrets as MemorySecrets).onDelete = (_) =>
          throw StateError('keychain');
      await tester.tap(find.text('Forgot PIN?'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Reset'));
      final problem = find.text('$appName couldn\'t start');
      await until(tester, () => problem.evaluate().isNotEmpty);
      expect(tester.takeException(), isStateError);
      await tester.pumpAndSettle();
      expect(find.byType(SettingsPage), findsNothing);
      expect(find.text('Hello there'), findsNothing);
      expect(find.text('Try again'), findsOneWidget);
      await closeApp(tester);
    },
  );

  testWidgets('Settings: turn on with a PIN, choose when, turn off with it', (
    tester,
  ) async {
    // Tall enough for the Security settings below Notifications.
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(home: SettingsPage(services: app.services, isAndroid: false)),
    );
    await tester.pump();
    // Under Privacy & security.
    await tester.ensureVisible(find.text('App lock'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('App lock'));
    await tester.pumpAndSettle();

    await tester.enterText(find.widgetWithText(TextField, 'New PIN'), '12');
    await tester.tap(find.text('Save'));
    await tester.pump();
    expect(find.text('Use 4 to 16 digits.'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'New PIN'), '482910');
    await tester.enterText(
      find.widgetWithText(TextField, 'Repeat the PIN'),
      '482911',
    );
    await tester.tap(find.text('Save'));
    await tester.pump();
    expect(find.text('The PINs don\'t match.'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, 'Repeat the PIN'),
      '482910',
    );
    await tester.tap(find.text('Save'));
    await until(tester, () => app.services.lock.enabled);
    await tester.pumpAndSettle();

    expect(find.text('After 1 minute'), findsOneWidget);
    expect(find.text('Change PIN'), findsOneWidget);
    await tester.tap(find.text('After 1 minute'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Immediately').last);
    await tester.pumpAndSettle();
    expect(app.services.lock.timeout.name, 'immediately');

    await tester.tap(find.text('App lock'));
    await tester.pumpAndSettle();
    expect(find.text('Turn off the app lock?'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, 'Current PIN'),
      '000000',
    );
    await tester.tap(find.text('Continue'));
    await until(tester, () => find.text('Wrong PIN.').evaluate().isNotEmpty);
    await tester.enterText(
      find.widgetWithText(TextField, 'Current PIN'),
      '482910',
    );
    await tester.tap(find.text('Continue'));
    await until(tester, () => !app.services.lock.enabled);
    await tester.pumpAndSettle();
    expect(find.text('Change PIN'), findsNothing);
  });
}
