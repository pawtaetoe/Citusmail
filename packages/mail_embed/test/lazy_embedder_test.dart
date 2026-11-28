// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

/// [LazyEmbedder]: the model is loaded on first use, once, and dropped
/// when unused; a model that can't be loaded is not tried at every email.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:mail_embed/mail_embed.dart';
import 'package:test/test.dart';

final _bytes = File('test/fixtures/tiny.bin').readAsBytesSync();

void main() {
  test(
    'loads on first use only, and once for callers at the same time',
    () async {
      var reads = 0;
      final lazy = LazyEmbedder(() async {
        reads++;
        return Uint8List.fromList(_bytes);
      });
      expect(lazy.isLoaded, isFalse);
      expect(reads, 0);
      final [a, b] = await Future.wait([lazy.acquire(), lazy.acquire()]);
      expect(a, isNotNull);
      expect(identical(a, b), isTrue);
      expect(await lazy.acquire(), same(a));
      expect(reads, 1);
      expect(lazy.loads, 1);
      expect(lazy.tag, '${a!.asset.name}/${MailEmbedder.textVersion}');
      lazy.drop();
    },
  );

  test('is dropped after a few idle minutes, and loaded again when needed', () {
    fakeAsync((time) {
      var reads = 0;
      final lazy = LazyEmbedder(() async {
        reads++;
        return Uint8List.fromList(_bytes);
      }, keepFor: const Duration(minutes: 3));
      MailEmbedder? got;
      lazy.acquire().then((e) => got = e);
      time.flushMicrotasks();
      expect(got, isNotNull);
      expect(lazy.isLoaded, isTrue);
      // Used again within the time: kept.
      time.elapse(const Duration(minutes: 2));
      lazy.acquire();
      time.elapse(const Duration(minutes: 2));
      expect(lazy.isLoaded, isTrue);
      // Idle for longer: dropped.
      time.elapse(const Duration(minutes: 2));
      expect(lazy.isLoaded, isFalse);
      expect(lazy.tag, isNull);
      lazy.acquire();
      time.flushMicrotasks();
      expect(lazy.isLoaded, isTrue);
      expect(reads, 2);
      lazy.drop();
    });
  });

  test('a model that cannot be read gives none, and is not read again at '
      'once', () async {
    var reads = 0;
    var now = DateTime.utc(2026, 11, 28, 9);
    final lazy = LazyEmbedder(
      () async {
        reads++;
        return Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12]);
      },
      retryAfter: const Duration(minutes: 10),
      clock: () => now,
    );
    expect(await lazy.acquire(), isNull);
    expect(await lazy.acquire(), isNull);
    expect(reads, 1);
    now = now.add(const Duration(minutes: 11));
    expect(await lazy.acquire(), isNull);
    expect(reads, 2);
  });

  test(
    'stored vectors are 256-byte int8 and the same for the same mail',
    () async {
      final lazy = LazyEmbedder(() async => Uint8List.fromList(_bytes));
      final e = (await lazy.acquire())!;
      final a = e.embedStored(
        senderName: 'Rail',
        subject: 'Your ticket',
        body: 'Train to Vienna',
      );
      final b = e.embedStored(
        senderName: 'Rail',
        subject: 'Your ticket',
        body: 'Train to Vienna',
      );
      expect(a, isA<Int8List>());
      expect(a.length, e.dim);
      expect(a, b);
      final head = e.embedHead(senderName: 'Rail', subject: 'Your ticket');
      expect(head.length, e.dim);
      lazy.drop();
    },
  );
}
