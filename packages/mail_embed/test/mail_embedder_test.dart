// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

/// The embedder on a tiny made-up model (test/fixtures/tiny.bin, written
/// by tool/embeddings/make_fixture.py with the Python reference's tokens
/// and vectors in tiny_golden.json).
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:mail_embed/mail_embed.dart';
import 'package:test/test.dart';

final _bytes = File('test/fixtures/tiny.bin').readAsBytesSync();
final _golden = jsonDecode(
  File('test/fixtures/tiny_golden.json').readAsStringSync(),
) as Map<String, Object?>;

List<Map<String, Object?>> _cases(String key) =>
    (_golden[key]! as List<Object?>).cast<Map<String, Object?>>();

List<double> _floats(Object? list) => [
  for (final v in list! as List<Object?>) (v! as num).toDouble(),
];

double _cosine(List<double> a, List<double> b) {
  var dot = 0.0, na = 0.0, nb = 0.0;
  for (var i = 0; i < a.length; i++) {
    dot += a[i] * b[i];
    na += a[i] * a[i];
    nb += b[i] * b[i];
  }
  if (na == 0 && nb == 0) return 1;
  if (na == 0 || nb == 0) return 0;
  return dot / math.sqrt(na * nb);
}

void main() {
  final asset = EmbeddingAsset.fromBytes(_bytes);
  final embedder = MailEmbedder(asset);

  test('reads the model', () {
    expect(asset.name, 'tiny-fixture');
    expect(asset.dim, 8);
    expect(asset.pieceCount, 201);
    expect(asset.unkId, 1);
    expect(asset.lengthInBytes, _bytes.length);
    expect(asset.matrix.length, 201 * 8);
  });

  test('reads it from bytes that are not 4-byte aligned', () {
    final shifted = Uint8List(_bytes.length + 1)
      ..setRange(1, _bytes.length + 1, _bytes);
    final other = EmbeddingAsset.fromBytes(Uint8List.sublistView(shifted, 1));
    expect(
      MailEmbedder(other).embed('Your booking is confirmed'),
      embedder.embed('Your booking is confirmed'),
    );
  });

  test('refuses what is not a model', () {
    expect(
      () => EmbeddingAsset.fromBytes(
        Uint8List.fromList(utf8.encode('not a model at all')),
      ),
      throwsFormatException,
    );
    final truncated = Uint8List.sublistView(_bytes, 0, _bytes.length - 3);
    expect(() => EmbeddingAsset.fromBytes(truncated), throwsA(anything));
  });

  test('normalises as the Python reference does', () {
    for (final c in _cases('texts')) {
      expect(
        embedder.tokenizer.normalised(c['text']! as String),
        c['normalised'],
        reason: jsonEncode(c['text']),
      );
    }
  });

  test('gives the Python reference\'s pieces', () {
    for (final c in _cases('texts')) {
      expect(
        embedder.tokenizer.encode(c['text']! as String).toList(),
        c['ids'],
        reason: '${jsonEncode(c['text'])}: ${c['pieces']}',
      );
    }
  });

  test('gives the Python reference\'s vectors', () {
    for (final c in _cases('texts')) {
      final v = embedder.embed(c['text']! as String);
      final want = _floats(c['vector']);
      expect(
        _cosine(v, want),
        greaterThan(0.999),
        reason: jsonEncode(c['text']),
      );
      for (var i = 0; i < v.length; i++) {
        expect(v[i], closeTo(want[i], 1e-5));
      }
    }
  });

  test('embeds emails as the Python reference does', () {
    for (final m in _cases('mails')) {
      final v = embedder.embedMail(
        senderName: m['sender_name'] as String?,
        subject: m['subject']! as String,
        body: m['body']! as String,
        bodyTokens: m['body_tokens']! as int,
      );
      expect(
        _cosine(v, _floats(m['vector'])),
        greaterThan(0.999),
        reason: '${m['subject']} ${m['body_tokens']}',
      );
    }
  });

  test('vectors have length one, or are zero with nothing known', () {
    final v = embedder.embed('Your booking is confirmed');
    var norm = 0.0;
    for (final x in v) {
      norm += x * x;
    }
    expect(norm, closeTo(1, 1e-6));
    expect(embedder.embed('').every((x) => x == 0), isTrue);
    expect(embedder.embed('   ').every((x) => x == 0), isTrue);
  });

  test('reads at most maxTokens pieces', () {
    final long = List.filled(50, 'booking hotel').join(' ');
    expect(embedder.tokenizer.encode(long).length, 100);
    expect(embedder.tokenizer.encode(long, maxTokens: 7).length, 7);
    expect(embedder.embed(long, maxTokens: 2), embedder.embed('booking hotel'));
  });

  test('the same text always gives the same vector', () {
    final a = embedder.embed('您的予約已确认 航班 已发货');
    embedder.embed('something else entirely');
    expect(embedder.embed('您的予約已确认 航班 已发货'), a);
  });

  group('int8', () {
    test('quantized vectors keep their cosines', () {
      final a = embedder.embed('Your booking is confirmed');
      final b = embedder.embed('your hotel booking');
      final qa = Int8Vectors.quantize(a);
      final qb = Int8Vectors.quantize(b);
      expect(qa.length, 8);
      expect(Int8Vectors.cosine(qa, qb), closeTo(_cosine(a, b), 0.02));
      expect(Int8Vectors.cosine(qa, qa), closeTo(1, 1e-9));
      expect(Int8Vectors.cosine(qa, Int8List(8)), 0);
    });

    test('the head gives chances that add up to one', () {
      final head = Int8Head(
        Int8List.fromList([for (var i = 0; i < 24; i++) (i * 37) % 255 - 127]),
        Float32List.fromList([0.01, 0.02, 0.03]),
        Float32List.fromList([0, 0.5, -0.5]),
      );
      final p = head.classify(Int8Vectors.quantize(embedder.embed('flight')));
      expect(p.length, 3);
      expect(p.reduce((a, b) => a + b), closeTo(1, 1e-9));
    });

    test('nearest neighbours, nearest first', () {
      final nn = Int8Neighbours(8);
      for (final (i, t) in [
        'flight',
        'hotel',
        'parcel shipped',
        'sale off',
      ].indexed) {
        nn.add(Int8Vectors.quantize(embedder.embed(t)), i);
      }
      expect(nn.length, 4);
      final found = nn.nearest(
        Int8Vectors.quantize(embedder.embed('hotel')),
        k: 2,
      );
      expect(found.first.label, 1);
      expect(found.first.cosine, closeTo(1, 1e-9));
      expect(found.length, 2);
      expect(found[0].cosine, greaterThanOrEqualTo(found[1].cosine));
    });
  });
}
