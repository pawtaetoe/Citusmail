// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

/// The bundled model (app/assets/models/): it is the manifest's file and
/// reads mail sensibly. And the Dart embedder against the Python
/// reference on it, given a golden file built with tool/embeddings
/// (README there):
///
///   MAIL_EMBED_GOLDEN=/x/golden.json dart test test/real_asset_test.dart
///
/// (MAIL_EMBED_ASSET picks another model file.) That part is skipped
/// without the golden file.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:mail_embed/mail_embed.dart';
import 'package:test/test.dart';

double _cosine(Float32List a, List<Object?> b) {
  var dot = 0.0, na = 0.0, nb = 0.0;
  for (var i = 0; i < a.length; i++) {
    final y = (b[i]! as num).toDouble();
    dot += a[i] * y;
    na += a[i] * a[i];
    nb += y * y;
  }
  if (na == 0 && nb == 0) return 1;
  return dot / math.sqrt(na * nb);
}

const _bundled = '../../app/assets/models/mail-embed-54k-256d.bin';

void main() {
  final assetPath = Platform.environment['MAIL_EMBED_ASSET'] ?? _bundled;
  final goldenPath = Platform.environment['MAIL_EMBED_GOLDEN'];
  final skip = goldenPath == null ? 'set MAIL_EMBED_GOLDEN to run' : null;

  test('the bundled model is the manifest\'s, and reads mail sensibly', () {
    final manifest = jsonDecode(
      File(_bundled.replaceFirst('.bin', '.manifest.json')).readAsStringSync(),
    ) as Map<String, Object?>;
    final bytes = File(_bundled).readAsBytesSync();
    expect(bytes.length, manifest['bytes']);
    final asset = EmbeddingAsset.fromBytes(bytes);
    expect(asset.name, manifest['name']);
    expect(asset.dim, manifest['dim']);
    expect(asset.pieceCount, manifest['vocab']);
    expect(embeddingTag(asset), 'mail-embed-54k-256d/1');
    final e = MailEmbedder(asset);
    Int8List v(String name, String subject, String body) =>
        e.embedStored(senderName: name, subject: subject, body: body);
    final ticket = v('Rail', 'Your e-ticket', 'Train to Vienna, coach 5');
    final german = v('Bahn', 'Ihre Fahrkarte', 'Zug nach Wien, Wagen 5');
    final parcel = v('Post', 'Your parcel is on its way', 'Tracking 1Z99');
    expect(
      Int8Vectors.cosine(ticket, german),
      greaterThan(Int8Vectors.cosine(ticket, parcel)),
    );
  });

  test('tokens and vectors match the Python reference', skip: skip, () {
    final asset = EmbeddingAsset.fromBytes(File(assetPath).readAsBytesSync());
    final golden = jsonDecode(
      File(goldenPath!).readAsStringSync(),
    ) as Map<String, Object?>;
    final embedder = MailEmbedder(asset);
    var idsSame = 0;
    var worst = 1.0;
    final texts = golden['texts']! as List<Object?>;
    final wrong = <String>[];
    for (final c in texts.cast<Map<String, Object?>>()) {
      final text = c['text']! as String;
      final ids = embedder.tokenizer.encode(text).toList();
      final want = (c['ids']! as List<Object?>).cast<int>();
      if (_listEquals(ids, want)) {
        idsSame++;
      } else if (wrong.length < 5) {
        wrong.add(
          '${jsonEncode(text.substring(0, math.min(60, text.length)))}'
          '\n  dart   ${ids.take(16).toList()}\n  python ${want.take(16).toList()}',
        );
      }
      final cos = _cosine(embedder.embed(text), c['vector']! as List<Object?>);
      if (cos < worst) worst = cos;
    }
    var worstMail = 1.0;
    final mails = golden['mails']! as List<Object?>;
    for (final m in mails.cast<Map<String, Object?>>()) {
      final v = embedder.embedMail(
        senderName: m['sender_name'] as String?,
        subject: m['subject']! as String,
        body: m['body']! as String,
        bodyTokens: m['body_tokens']! as int,
      );
      final cos = _cosine(v, m['vector']! as List<Object?>);
      if (cos < worstMail) worstMail = cos;
    }
    // ignore: avoid_print
    print(
      'ids identical: $idsSame of ${texts.length}; worst cosine: texts '
      '${worst.toStringAsFixed(6)}, emails ${worstMail.toStringAsFixed(6)} '
      '(${mails.length})\n${wrong.join('\n')}',
    );
    expect(wrong, isEmpty);
    expect(worst, greaterThan(0.999));
    expect(worstMail, greaterThan(0.999));
  });
}

bool _listEquals(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
