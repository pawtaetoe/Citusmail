// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// The app's sync engine while the app is hidden: on phones it pauses once
// the app stays away, so Android's background path takes over the mail,
// and starts again on return. On desktop it keeps running.

import 'dart:async';

import 'package:citusmail/src/features/inbox/state/foreground_sync.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late List<String> calls;
  late Completer<void> stopping;
  late Completer<void> starting;

  ForegroundSync sync({
    bool pauseWhenHidden = true,
    Duration pauseAfter = Duration.zero,
  }) => ForegroundSync(
    start: () async {
      calls.add('start');
      await starting.future;
    },
    stop: () async {
      calls.add('stop');
      await stopping.future;
      calls.add('stopped');
    },
    pauseWhenHidden: pauseWhenHidden,
    pauseAfter: pauseAfter,
  );

  /// Lets timers due now fire, and the changes they start run.
  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 5));

  setUp(() {
    calls = [];
    stopping = Completer<void>()..complete();
    starting = Completer<void>()..complete();
  });

  test('hidden on a phone: pauses, then starts again on return', () async {
    final s = sync();
    await s.begin();
    s.hidden();
    await settle();
    expect(calls, ['start', 'stop', 'stopped']);
    expect(s.paused, isTrue);

    expect(s.shown(), isTrue, reason: 'restarted: it syncs every account');
    await settle();
    expect(calls, ['start', 'stop', 'stopped', 'start']);
    expect(s.paused, isFalse);
  });

  test('a short switch away keeps the connections', () async {
    final s = sync(pauseAfter: const Duration(minutes: 1));
    await s.begin();
    s.hidden();
    expect(s.shown(), isFalse, reason: 'not paused: the usual look');
    await settle();
    expect(calls, ['start']);
  });

  test('hidden twice pauses once; back while running changes nothing', () {
    final s = sync()
      ..hidden()
      ..hidden();
    return settle()
        .then((_) {
          expect(calls, ['stop', 'stopped']);
          s.hidden();
          return settle();
        })
        .then((_) {
          expect(calls, ['stop', 'stopped'], reason: 'already paused');
          expect(s.shown(), isTrue);
          expect(s.shown(), isFalse);
        });
  });

  test('desktop: a minimized window keeps syncing', () async {
    final s = sync(pauseWhenHidden: false);
    await s.begin();
    s.hidden();
    await settle();
    expect(calls, ['start']);
    expect(s.shown(), isFalse);
  });

  test('starts again only once it has stopped', () async {
    stopping = Completer<void>();
    final s = sync()..hidden();
    await settle();
    expect(s.shown(), isTrue);
    await settle();
    expect(calls, ['stop'], reason: 'still stopping');
    stopping.complete();
    await settle();
    expect(calls, ['stop', 'stopped', 'start']);
  });

  test('a failed start is not fatal: the next change still runs', () async {
    var fail = true;
    final s = ForegroundSync(
      start: () async {
        calls.add('start');
        if (fail) throw StateError('worker gone');
      },
      stop: () async => calls.add('stop'),
      pauseWhenHidden: true,
      pauseAfter: Duration.zero,
    );
    await s.begin();
    fail = false;
    s.hidden();
    await settle();
    s.shown();
    await settle();
    expect(calls, ['start', 'stop', 'start']);
  });

  test('closed while hidden: no pause after it', () async {
    final s = sync(pauseAfter: const Duration(milliseconds: 1))
      ..hidden()
      ..dispose();
    await settle();
    expect(calls, isEmpty);
    expect(s.paused, isFalse);
  });

  test('closed while a resume is starting: stopped again', () async {
    final s = sync()..hidden();
    await settle();
    starting = Completer<void>();
    expect(s.shown(), isTrue);
    await settle();
    expect(calls, ['stop', 'stopped', 'start'], reason: 'still starting');
    s.dispose();
    starting.complete();
    await settle();
    expect(calls, ['stop', 'stopped', 'start', 'stop', 'stopped']);
    s.hidden();
    expect(s.shown(), isFalse, reason: 'closed: no more changes');
    await settle();
    expect(calls, hasLength(5));
  });

  test('closed before a queued resume begins: it never starts', () async {
    stopping = Completer<void>();
    final s = sync()..hidden();
    await settle();
    expect(s.shown(), isTrue);
    s.dispose();
    stopping.complete();
    await settle();
    expect(calls, ['stop', 'stopped']);
  });

  test('a failed start while closing still stops', () async {
    final s = ForegroundSync(
      start: () async {
        calls.add('start');
        await starting.future;
        throw StateError('worker gone');
      },
      stop: () async => calls.add('stop'),
      pauseWhenHidden: true,
      pauseAfter: Duration.zero,
    );
    starting = Completer<void>();
    unawaited(s.begin());
    await settle();
    s.dispose();
    starting.complete();
    await settle();
    expect(calls, ['start', 'stop']);
  });
}
