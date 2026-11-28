// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

/// Measures the embedder: load time, memory, emails per second at each
/// body length, and the head's and the nearest-neighbour search's cost.
/// Feed it a model and made-up mail (JSON lines with sender_name,
/// subject, text; packages/mail_sort/tool/export_mail_samples.dart):
///
///   dart run tool/bench.dart MODEL.bin MAIL.jsonl          # JIT
///   dart compile exe tool/bench.dart -o /tmp/bench && /tmp/bench MODEL.bin MAIL.jsonl
///
/// With the model alone, only its load time and memory.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:mail_embed/mail_embed.dart';

int _rssMb() => ProcessInfo.currentRss ~/ (1024 * 1024);

void main(List<String> args) {
  final rss0 = _rssMb();
  final mail = [
    if (args.length > 1)
      for (final line in File(args[1]).readAsLinesSync())
        jsonDecode(line) as Map<String, Object?>,
  ];
  // Long bodies, so that every cap is reached: each email's text
  // repeated to at least 4000 characters.
  String long(String s) {
    if (s.isEmpty) return s;
    final b = StringBuffer();
    while (b.length < 4000) {
      b
        ..write(s)
        ..write('\n');
    }
    return b.toString();
  }

  final emails = [
    for (final m in mail)
      (
        name: m['sender_name'] as String?,
        subject: m['subject']! as String,
        body: m['text']! as String,
        longBody: long(m['text']! as String),
      ),
  ];
  final rss1 = _rssMb();

  final watch = Stopwatch()..start();
  final bytes = File(args[0]).readAsBytesSync();
  final read = watch.elapsedMicroseconds;
  final asset = EmbeddingAsset.fromBytes(bytes);
  final parsed = watch.elapsedMicroseconds;
  final embedder = MailEmbedder(asset);
  final built = watch.elapsedMicroseconds;
  embedder.embed('Your booking is confirmed');
  final first = watch.elapsedMicroseconds;
  final rss2 = _rssMb();
  stdout
    ..writeln(
      'model ${asset.name}: ${(asset.lengthInBytes / 1e6).toStringAsFixed(2)} MB, '
      '${asset.pieceCount} pieces x ${asset.dim}',
    )
    ..writeln(
      'load: read ${(read / 1000).toStringAsFixed(1)} ms, parse '
      '${((parsed - read) / 1000).toStringAsFixed(1)} ms, tokenizer table '
      '${((built - parsed) / 1000).toStringAsFixed(1)} ms '
      '(${(embedder.tokenizer.tableBytes / 1e6).toStringAsFixed(2)} MB), '
      'first embedding (normaliser table) '
      '${((first - built) / 1000).toStringAsFixed(1)} ms',
    )
    ..writeln(
      'resident memory: $rss0 MB at start, $rss1 MB with the test mail, '
      '$rss2 MB with the model loaded (+${rss2 - rss1} MB)',
    );

  if (emails.isEmpty) return; // the model's load and memory only

  // Warm up (the JIT compiles the hot loops).
  for (final e in emails.take(500)) {
    embedder.embedMail(senderName: e.name, subject: e.subject, body: e.body);
  }

  for (final n in [32, 64, 128, 256]) {
    for (final useLong in [false, true]) {
      var tokens = 0;
      final w = Stopwatch()..start();
      var count = 0;
      var sink = 0.0;
      while (w.elapsedMilliseconds < 1500) {
        for (final e in emails) {
          final v = embedder.embedMail(
            senderName: e.name,
            subject: e.subject,
            body: useLong ? e.longBody : e.body,
            bodyTokens: n,
          );
          sink += v[0];
          count++;
        }
      }
      final us = w.elapsedMicroseconds / count;
      // Pieces per email, once.
      for (final e in emails) {
        tokens += embedder.tokenizer
            .encode('${e.name ?? ''}\n${e.subject}', maxTokens: 64)
            .length;
        final body = useLong ? e.longBody : e.body;
        tokens += embedder.tokenizer
            .encode(
              body.length > n * 6 ? body.substring(0, n * 6) : body,
              maxTokens: n,
            )
            .length;
      }
      stdout.writeln(
        'N=$n ${useLong ? 'long bodies ' : 'as written  '}: '
        '${(1e6 / us).toStringAsFixed(0)} emails/s, '
        '${us.toStringAsFixed(1)} us each, '
        '${(tokens / emails.length).toStringAsFixed(0)} pieces each'
        '${sink.isNaN ? '!' : ''}',
      );
    }
  }

  // Split: tokenizing alone vs pooling.
  {
    final w = Stopwatch()..start();
    var count = 0;
    while (w.elapsedMilliseconds < 1000) {
      for (final e in emails) {
        embedder.tokenizer.encode(
          e.longBody.substring(0, math.min(768, e.longBody.length)),
          maxTokens: 128,
        );
        count++;
      }
    }
    stdout.writeln(
      'tokenize 768 chars of body alone: '
      '${(w.elapsedMicroseconds / count).toStringAsFixed(1)} us',
    );
  }

  // The head: 12 classes x 256, int8.
  final r = math.Random(1);
  final head = Int8Head(
    Int8List.fromList([
      for (var i = 0; i < 12 * asset.dim; i++) r.nextInt(255) - 127,
    ]),
    Float32List.fromList(List.filled(12, 0.01)),
    Float32List(12),
  );
  final vectors = [
    for (final e in emails.take(2000))
      Int8Vectors.quantize(
        embedder.embedMail(
          senderName: e.name,
          subject: e.subject,
          body: e.body,
        ),
      ),
  ];
  {
    final w = Stopwatch()..start();
    var count = 0;
    var sink = 0.0;
    while (w.elapsedMilliseconds < 1000) {
      for (final v in vectors) {
        sink += head.classify(v)[0];
        count++;
      }
    }
    stdout.writeln(
      'head (12 x ${asset.dim} int8): '
      '${(w.elapsedMicroseconds / count).toStringAsFixed(2)} us per email'
      '${sink.isNaN ? '!' : ''}',
    );
  }
  for (final stored in [100, 300, 1000]) {
    final nn = Int8Neighbours(asset.dim);
    for (var i = 0; i < stored; i++) {
      nn.add(vectors[i], i % 3);
    }
    final w = Stopwatch()..start();
    var count = 0;
    while (w.elapsedMilliseconds < 1000) {
      for (final v in vectors.skip(1000).take(500)) {
        nn.nearest(v, k: 3);
        count++;
      }
    }
    stdout.writeln(
      'nearest 3 of $stored stored vectors: '
      '${(w.elapsedMicroseconds / count).toStringAsFixed(1)} us per email',
    );
  }
  stdout.writeln('resident memory at the end: ${_rssMb()} MB');
}
