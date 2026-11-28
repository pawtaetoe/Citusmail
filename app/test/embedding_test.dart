// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// The text embedding (app/assets/models/): nothing reads it at start-up
// or on the UI isolate; the sync worker and the store reader read it when
// they need it. The backfill's pace follows the power: on a desktop by
// mains or battery, on Android only while charging and never in battery
// saving, stopping when charging stops.

import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:citusmail/src/background/background_vectors.dart';
import 'package:citusmail/src/services/embedding_model.dart';
import 'package:citusmail/src/services/store_reader.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_embed/mail_embed.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_sync/mail_sync.dart';

import 'support/test_app.dart';

/// The bundled model, from the app's folder.
const _asset = 'assets/models/mail-embed-54k-256d.bin';

/// Reads the model as the app does ([EmbeddingModel.bytes]), noting in
/// [log] the isolate that asked, before anything else.
EmbeddingBytes _logging(String log) => () async {
  File(
    log,
  ).writeAsStringSync('${Isolate.current.debugName}\n', mode: FileMode.append);
  return EmbeddingModel.bytes(file: _asset);
};

StoreTask<(String?, bool)> _embedHere() => (store) async {
  final embedder = await StoreReader.embedder?.acquire();
  return (Isolate.current.debugName, embedder != null);
};

StoreTask<int> _count() =>
    (store) => store.messages.list(const MessageQuery(limit: 10)).length;

Duration? _brisk() => Duration.zero;

void main() {
  group('the UI isolate', () {
    late TestApp app;
    late String log;
    setUp(() async {
      EmbeddingModel.markUiIsolate();
      app = await TestApp.create(
        readsInIsolate: true,
        embeddingModel: _logging(
          log = '${Directory.systemTemp.createTempSync('embed_log').path}/log',
        ),
      );
    });
    tearDown(() => app.dispose());

    List<String> readers() =>
        File(log).existsSync() ? File(log).readAsLinesSync() : const [];

    test('never reads the model', () async {
      expect(EmbeddingModel.onUiIsolate, isTrue);
      await expectLater(
        EmbeddingModel.bytes(file: _asset),
        throwsA(isA<StateError>()),
      );
    });

    test('nothing reads it at start-up; the worker and the helper isolate '
        'read it when they need it', () async {
      // Started, and a long read done: nothing read the model.
      expect(await app.services.reads.run(_count()), greaterThan(0));
      expect(readers(), isEmpty);

      // The worker embeds the stored mail: it reads the model itself.
      final total = app.store.vectors.pendingCount(model: 'any');
      expect(total, greaterThan(0));
      final result = await app.services.worker.backfillVectors(policy: _brisk);
      expect(result!.embedded, total);
      expect(result.left, 0);
      expect(readers(), ['sync worker']);
      expect(app.store.vectors.pendingCount(model: 'mail-embed-54k-256d/1'), 0);

      // A task that wants it in the helper isolate reads it there.
      final (where, loaded) = await app.services.reads.run(_embedHere());
      expect(where, 'store reader');
      expect(loaded, isTrue);
      expect(readers(), ['sync worker', 'store reader']);
      expect(readers(), isNot(contains(Isolate.current.debugName)));

      // Inline (on this isolate), tasks have no model.
      final (here, none) = await StoreReader.inline(app.store)
          .run(_embedHere());
      expect(here, Isolate.current.debugName);
      expect(none, isFalse);
      expect(readers(), hasLength(2));
    });

    testWidgets('a desktop embeds what is missing after start-up, in the '
        'worker', (tester) async {
      int? embedded;
      unawaited(
        app.services
            .embedWhenIdle(idle: const Duration(seconds: 1), policy: _brisk)
            .then((n) => embedded = n),
      );
      await tester.pump();
      expect(readers(), isEmpty, reason: 'nothing before the first frame');
      await tester.pump(const Duration(seconds: 1));
      for (var i = 0; i < 200 && embedded == null; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
      }
      expect(embedded, greaterThan(0));
      expect(readers(), ['sync worker']);
      await tester.runAsync(app.services.dispose);
    });
  });

  group('power', () {
    test('a desktop goes briskly on mains, slowly when it cannot tell, and '
        'not on battery', () {
      expect(
        desktopBackfillPace(const PowerState(charging: true)),
        const Duration(milliseconds: 10),
      );
      expect(
        desktopBackfillPace(PowerState.unknown),
        const Duration(milliseconds: 250),
      );
      expect(desktopBackfillPace(const PowerState(charging: false)), isNull);
      expect(
        desktopBackfillPace(const PowerState(charging: true, powerSave: true)),
        isNull,
      );
    });

    test('Linux: from the kernel\'s power supplies', () {
      final root = Directory.systemTemp.createTempSync('power_supply');
      addTearDown(() => root.deleteSync(recursive: true));
      void supply(String name, Map<String, String> files) {
        final dir = Directory('${root.path}/$name')..createSync();
        for (final MapEntry(:key, :value) in files.entries) {
          File('${dir.path}/$key').writeAsStringSync('$value\n');
        }
      }

      expect(DesktopPower.linux(root.path).charging, isNull);
      supply('BAT0', {
        'type': 'Battery',
        'status': 'Discharging',
        'capacity': '60',
      });
      supply('hidpp_battery_0', {
        'type': 'Battery',
        'scope': 'Device',
        'status': 'Charging',
      });
      supply('AC', {'type': 'Mains', 'online': '0'});
      expect(DesktopPower.linux(root.path).charging, isFalse);
      File('${root.path}/AC/online').writeAsStringSync('1\n');
      expect(DesktopPower.linux(root.path).charging, isTrue);
      expect(
        DesktopPower.linux('${root.path}/none').charging,
        isNull,
        reason: 'no power supplies to read',
      );
    });

    group('Android backfill', () {
      late TestApp app;
      setUp(() async {
        app = await TestApp.create();
        final inbox = app.store.mailboxes.inbox(
          app.store.accounts.all().single.id,
        )!;
        app.store.messages.upsertSummaries(inbox.id, [
          for (var i = 0; i < 1000; i++)
            MessageSummary(
              uid: 1000 + i,
              receivedAt: DateTime.utc(2026, 6).add(Duration(hours: i)),
              subject: 'Your order $i has shipped',
              snippet: 'Track it with code $i',
              from: MailAddress(
                displayName: 'Shop',
                localPart: 'orders',
                domain: 'shop$i.example',
              ),
            ),
        ]);
      });
      tearDown(() => app.dispose());

      ({LazyEmbedder lazy, List<int> reads}) model() {
        final reads = <int>[];
        return (
          lazy: LazyEmbedder(() async {
            reads.add(1);
            return Uint8List.fromList(File(_asset).readAsBytesSync());
          }),
          reads: reads,
        );
      }

      test(
        'stops when charging stops, and goes on when charging again',
        () async {
          final (:lazy, :reads) = model();
          final vectors = MailVectors(app.store, lazy);
          var asked = 0;
          final first = await BackgroundVectors.run(
            app.store,
            vectors,
            // Charging for one page, then unplugged.
            power: () async => PowerState(charging: asked++ == 0),
          );
          expect(first.stoppedEarly, isTrue);
          expect(first.embedded, 400);
          expect(first.left, greaterThan(0));
          final rest = await BackgroundVectors.run(
            app.store,
            vectors,
            power: () async => const PowerState(charging: true),
          );
          expect(rest.left, 0);
          expect(first.embedded + rest.embedded, greaterThanOrEqualTo(1000));
          expect(reads, [1]);
          lazy.drop();
        },
      );

      test('is skipped in battery saving (the model is not even read), '
          'with a low battery, and on battery', () async {
        for (final power in [
          const PowerState(charging: true, powerSave: true),
          const PowerState(charging: true, batteryLow: true),
          const PowerState(charging: false),
          PowerState.unknown,
        ]) {
          final (:lazy, :reads) = model();
          final result = await BackgroundVectors.run(
            app.store,
            MailVectors(app.store, lazy),
            power: () async => power,
          );
          expect(result.embedded, 0, reason: '$power');
          expect(result.stoppedEarly, isTrue);
          expect(reads, isEmpty, reason: '$power: nothing read');
        }
      });

      test(
        'stops after the step under way when Android stops the work',
        () async {
          final (:lazy, reads: _) = model();
          var steps = 0;
          final result = await BackgroundVectors.run(
            app.store,
            MailVectors(app.store, lazy),
            power: () async => const PowerState(charging: true),
            stopped: () => ++steps > 5,
          );
          expect(result.stoppedEarly, isTrue);
          expect(result.embedded, lessThan(400));
          lazy.drop();
        },
      );
    });
  });
}
