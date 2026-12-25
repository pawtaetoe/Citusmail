// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Each email's vector (package:mail_embed) is made where the sync stores
// it, in the same short write steps, and the isolate keeps turning
// between them; a body that arrives later remakes it; the backfill goes
// newest first in yielding steps, stops when its policy says so (charging
// stopped, power saving) and carries on where it stopped. Ends with a
// printout of the embedding's speed and the backfill estimate.

// Speeds are printed for the record.
// ignore_for_file: avoid_print

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:mail_embed/mail_embed.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_sort/mail_sort.dart';
import 'package:mail_store/mail_store.dart';
import 'package:mail_sync/mail_sync.dart';
import 'package:test/test.dart';

import 'support/fake_imap.dart';
import 'support/stalls.dart';

/// The model the app bundles.
const _model = '../../app/assets/models/mail-embed-54k-256d.bin';

Future<Uint8List> _bundled() => File(_model).readAsBytes();

/// The largest gap between the turns of a 1 ms timer while [work] runs on
/// this isolate, but for a few stalls ([longestButStalls]): how long the
/// isolate was busy at a stretch.
Future<({T result, Duration longest, int turns})> _turning<T>(
  Future<T> Function() work,
) async {
  final watch = Stopwatch()..start();
  var last = Duration.zero;
  final gaps = <Duration>[];
  final timer = Timer.periodic(const Duration(milliseconds: 1), (_) {
    final now = watch.elapsed;
    gaps.add(now - last);
    last = now;
  });
  final result = await work();
  timer.cancel();
  return (result: result, longest: longestButStalls(gaps), turns: gaps.length);
}

void main() {
  final skip = FakeImap.skipReason;
  late Directory directory;
  late MailStore store;
  setUp(() {
    directory = Directory.systemTemp.createTempSync('vectors_test');
    store = MailStore.open('${directory.path}/mail.db', DatabaseKey.generate());
  });
  tearDown(() {
    store.close();
    directory.deleteSync(recursive: true);
  });

  MailVectors vectorsFor(MailStore store) =>
      MailVectors(store, LazyEmbedder(_bundled));

  group('while syncing', skip: skip, () {
    test('summaries get their vectors in the write steps that store them, '
        'and the isolate keeps turning', () async {
      /// Syncs 1500 new emails into [into]; how long this isolate was
      /// busy at a stretch.
      Future<({Duration longest, int turns})> sync(
        MailStore into,
        MailVectors? vectors,
      ) async {
        final server = await FakeImap.start(condstore: true);
        addTearDown(server.close);
        final account = server.addAccount(into);
        final inbox = server.folders['INBOX']!;
        for (var i = 0; i < 1500; i++) {
          inbox.add(
            subject: i.isEven
                ? 'Your parcel $i is on its way'
                : 'Ihre Rechnung Nummer $i',
            from: 'shop$i@x.example',
          );
        }
        final engine = SyncEngine(
          into,
          server.connector(),
          classifier: const HeaderRuleClassifier(),
          settings: const SyncSettings(initialWindow: 2000),
          vectors: vectors,
        );
        addTearDown(engine.dispose);
        final run = await _turning(() => engine.syncAccount(account.id));
        expect(run.result!.mailboxes.values.single.added, 1500);
        return (longest: run.longest, turns: run.turns);
      }

      // The same sync without vectors, for comparison.
      final plain = MailStore.open(
        '${directory.path}/plain.db',
        DatabaseKey.generate(),
      );
      addTearDown(plain.close);
      final without = await sync(plain, null);

      final vectors = vectorsFor(store);
      // Loaded (and its tables built) before, so only the embedding of
      // each step is timed below.
      (await vectors.ready())!.embed('warm up');
      final run = await sync(store, vectors);
      final tag = vectors.model.tag!;
      expect(tag, 'mail-embed-54k-256d/1');
      expect(store.vectors.count(model: tag), 1500);
      expect(store.vectors.pendingCount(model: tag), 0);
      expect(store.vectors.texts([MessageId(1)]).single.fromBody, isFalse);
      print(
        'sync of 1500 summaries: longest busy stretch '
        '${without.longest.inMilliseconds} ms without vectors '
        '(${without.turns} timer turns), ${run.longest.inMilliseconds} ms '
        'with them (${run.turns} turns)',
      );
      // Steps are sized to about 8 ms, embedding included: a stretch is
      // one step and its store work, never a whole FETCH of 100. A busy
      // machine stalls both syncs alike, so the bound also scales with
      // the same sync without vectors.
      final bound = without.longest * 2 > const Duration(milliseconds: 80)
          ? without.longest * 2
          : const Duration(milliseconds: 80);
      expect(run.longest, lessThan(bound));
      expect(run.turns, greaterThan(50));
    });

    test('a body downloaded later remakes the vector from the body', () async {
      final server = await FakeImap.start(condstore: true);
      addTearDown(server.close);
      final account = server.addAccount(store);
      server.folders['INBOX']!.add(subject: 'Booking confirmed');
      final engine = SyncEngine(
        store,
        server.connector(),
        classifier: const HeaderRuleClassifier(),
        vectors: vectorsFor(store),
      );
      addTearDown(engine.dispose);
      await engine.syncAccount(account.id);
      final id = store.messages
          .list(
            MessageQuery(
              mailboxIds: [store.mailboxes.inbox(account.id)!.id],
              limit: 1,
            ),
          )
          .single
          .id;
      final tag = engine.vectors!.model.tag!;
      final before = store.vectors.of([id], model: tag)[id]!;
      await engine.loadBody(id);
      expect(store.vectors.texts([id]).single.fromBody, isTrue);
      expect(store.vectors.pendingCount(model: tag), 0);
      expect(store.vectors.of([id], model: tag)[id], isNot(before));
    });
  });

  group('backfill', () {
    /// [n] stored summaries without vectors, the newest last.
    List<MessageId> seed(int n) {
      final account = store.accounts.add(
        NewAccount(
          email: 'alice@citusmail.test',
          username: 'alice@citusmail.test',
          imap: ServerSettings(
            host: 'mail.citusmail.test',
            port: 993,
            security: ConnectionSecurity.implicitTls,
          ),
          smtp: ServerSettings(
            host: 'mail.citusmail.test',
            port: 465,
            security: ConnectionSecurity.implicitTls,
          ),
        ),
      );
      final inbox = store.mailboxes.replaceAll(account.id, [
        ImapMailboxInfo(encodedName: 'INBOX', delimiter: '/', attributes: {}),
      ]).single;
      final ids = <MessageId>[];
      for (var i = 0; i < n; i += 500) {
        ids.addAll(
          store.messages.upsertSummaries(inbox.id, [
            for (var j = i; j < i + 500 && j < n; j++)
              MessageSummary(
                uid: j + 1,
                receivedAt: DateTime.utc(2026, 1, 1).add(Duration(hours: j)),
                subject: [
                  'Your booking at Hotel Lindenhof is confirmed',
                  'Votre colis est en route',
                  '您的订单已发货',
                  'Invoice for November',
                ][j % 4],
                snippet: 'Reference ${j * 7919 % 100000}, see you soon',
                from: MailAddress(
                  displayName: 'Sender $j',
                  localPart: 's$j',
                  domain: 'shop${j % 50}.example',
                ),
              ),
          ]),
        );
      }
      return ids;
    }

    test('newest first, in yielding steps, and resumable', () async {
      final ids = seed(1200);
      final vectors = vectorsFor(store);
      final backfill = VectorBackfill(store, vectors, page: 300);
      final first = await backfill.run(
        policy: () => const Duration(milliseconds: 1),
        max: 100,
      );
      expect(first.embedded, 100);
      final tag = vectors.model.tag!;
      // The newest 100.
      expect(store.vectors.of(ids.sublist(1100), model: tag).length, 100);
      expect(store.vectors.of(ids.sublist(0, 1100), model: tag), isEmpty);

      // The app closed and opened again: a new run goes on with the rest.
      final run = await _turning(
        () => VectorBackfill(
          store,
          vectorsFor(store),
          page: 300,
        ).run(policy: () => const Duration(milliseconds: 1)),
      );
      expect(run.result.embedded, 1100);
      expect(run.result.left, 0);
      expect(run.result.stoppedEarly, isFalse);
      expect(store.vectors.count(model: tag), 1200);
      // Loading the model is one stretch; after that, one step each.
      expect(run.longest, lessThan(const Duration(milliseconds: 200)));
      expect(run.turns, greaterThan(20));
    });

    test('stops when the policy says so (charging stopped) and when '
        'stopped, and goes on later', () async {
      seed(900);
      final vectors = vectorsFor(store);
      var pages = 0;
      // Charging for two pages, then unplugged.
      final unplugged = await VectorBackfill(
        store,
        vectors,
        page: 200,
      ).run(policy: () => pages++ < 2 ? Duration.zero : null);
      expect(unplugged.embedded, 400);
      expect(unplugged.stoppedEarly, isTrue);
      expect(unplugged.left, 500);

      // Power saving from the start: nothing at all.
      final saving = await VectorBackfill(
        store,
        vectors,
      ).run(policy: () => null);
      expect(saving.embedded, 0);
      expect(saving.stoppedEarly, isTrue);

      // Stopped by the caller (the worker closing) between steps.
      var steps = 0;
      final closing = await VectorBackfill(
        store,
        vectors,
        page: 200,
      ).run(policy: () => Duration.zero, stopped: () => ++steps > 3);
      expect(closing.stoppedEarly, isTrue);
      expect(closing.embedded, lessThan(500));

      final rest = await VectorBackfill(
        store,
        vectors,
      ).run(policy: () => Duration.zero);
      expect(rest.left, 0);
      expect(unplugged.embedded + closing.embedded + rest.embedded, 900);
    });

    test('a recent catch-up embeds only mail since then', () async {
      seed(300);
      final vectors = vectorsFor(store);
      final recent = await VectorBackfill(store, vectors).run(
        policy: () => Duration.zero,
        since: DateTime.utc(2026, 1, 1).add(const Duration(hours: 250)),
      );
      expect(recent.embedded, 50);
      expect(recent.left, 250);
    });

    test('without the model, nothing is made and nothing fails', () async {
      seed(10);
      final vectors = MailVectors(
        store,
        LazyEmbedder(() async => throw const FileSystemException('none')),
      );
      final result = await VectorBackfill(
        store,
        vectors,
      ).run(policy: () => Duration.zero);
      expect(result.embedded, 0);
      expect(result.stoppedEarly, isTrue);
    });

    test(
      'benchmark: embeddings per second and the backfill estimate',
      () async {
        seed(3000);
        final rss0 = ProcessInfo.currentRss;
        final lazy = LazyEmbedder(_bundled);
        final embedder = (await lazy.acquire())!;
        final rss1 = ProcessInfo.currentRss;
        final texts = store.vectors.pending(model: lazy.tag!, limit: 3000);
        // Embedding alone: sender name, subject and a preview each.
        final watch = Stopwatch()..start();
        for (final t in texts) {
          embedder.embedStored(
            senderName: t.senderName,
            subject: t.subject,
            body: t.text,
          );
        }
        final embedUs = watch.elapsedMicroseconds / texts.length;
        // A long body (128 pieces of a 4,000-character text).
        final long = List.filled(
          80,
          'Your booking reference ABC123 for '
          'two nights at Hotel Lindenhof, breakfast included.',
        ).join(' ');
        watch
          ..reset()
          ..start();
        for (var i = 0; i < 500; i++) {
          embedder.embedStored(
            senderName: 'Hotel Lindenhof',
            subject: 'Booking confirmed $i',
            body: long,
          );
        }
        final longUs = watch.elapsedMicroseconds / 500;
        // The backfill as it runs: reading, embedding and storing, in
        // steps with no pause.
        final result = await VectorBackfill(
          store,
          MailVectors(store, lazy),
        ).run(policy: () => Duration.zero);
        expect(result.embedded, 3000);
        final perEmailUs = result.busy.inMicroseconds / result.embedded;
        String s(double us) => (us / 1e6 * 30000).toStringAsFixed(1);
        print(
          'embedding: ${(1e6 / embedUs).round()} emails/s with a preview '
          '(${embedUs.toStringAsFixed(0)} µs), ${(1e6 / longUs).round()}/s '
          'with a long body (${longUs.toStringAsFixed(0)} µs); model loaded '
          'in ${lazy.lastLoad!.inMilliseconds} ms, resident memory '
          '+${((rss1 - rss0) / 1048576).toStringAsFixed(1)} MB\n'
          'backfill: ${(1e6 / perEmailUs).round()} emails/s busy '
          '(${perEmailUs.toStringAsFixed(0)} µs each: read, embed, store); '
          '30,000 emails: ${s(perEmailUs)} s here, about '
          '${s(perEmailUs * 4)} to ${s(perEmailUs * 6)} s of CPU on a '
          'low-end phone (4 to 6 times slower), plus the pauses',
        );
        lazy.drop();
      },
    );
  });
}
