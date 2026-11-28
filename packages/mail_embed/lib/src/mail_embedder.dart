// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:math' as math;
import 'dart:typed_data';

import 'embedding_asset.dart';
import 'tokenizer.dart';

/// Turns text into one vector: the mean of its pieces' rows, scaled to
/// length one (the model's own pooling). Same text, same vector, on every
/// device. Not safe to share between isolates; each isolate makes its
/// own, and one embedder embeds one text at a time.
final class MailEmbedder {
  MailEmbedder(this.asset) : tokenizer = UnigramTokenizer(asset);

  final EmbeddingAsset asset;
  final UnigramTokenizer tokenizer;

  /// What [embedMail] reads of the sender's name and the subject.
  static const headChars = 400;
  static const headTokens = 64;

  /// How many characters of the body are read per piece wanted.
  static const bodyCharsPerToken = 6;

  /// The default number of body pieces: the quality of the evaluation
  /// barely moves beyond it (docs/embedding-spike.md).
  static const defaultBodyTokens = 128;

  /// Changes whenever what [embedMail] reads changes (its limits, the
  /// pooling): stored vectors carry it in their tag ([embeddingTag]).
  static const textVersion = 1;

  int get dim => asset.dim;

  late final Float64List _sum = Float64List(asset.dim);
  int _count = 0;

  void _reset() {
    _sum.fillRange(0, _sum.length, 0);
    _count = 0;
  }

  void _add(Int32List ids) {
    final d = asset.dim;
    final m = asset.matrix;
    final scales = asset.scales;
    final sum = _sum;
    for (var t = 0; t < ids.length; t++) {
      final id = ids[t];
      final s = scales[id];
      final base = id * d;
      for (var i = 0; i < d; i++) {
        sum[i] += m[base + i] * s;
      }
    }
    _count += ids.length;
  }

  Float32List _result() {
    final out = Float32List(asset.dim);
    if (_count == 0) return out;
    var norm = 0.0;
    for (final v in _sum) {
      norm += v * v;
    }
    if (norm == 0) return out;
    final scale = 1 / math.sqrt(norm);
    for (var i = 0; i < out.length; i++) {
      out[i] = _sum[i] * scale;
    }
    return out;
  }

  /// [text]'s vector, from its first [maxTokens] known pieces. All zeros
  /// if it has none.
  Float32List embed(String text, {int maxTokens = 512}) {
    _reset();
    _add(tokenizer.encode(text, maxTokens: maxTokens));
    return _result();
  }

  /// An email's vector: the sender's name and the subject (at most
  /// [headTokens] pieces), then the start of the body (at most
  /// [bodyTokens] pieces), pooled together.
  Float32List embedMail({
    String? senderName,
    required String subject,
    required String body,
    int bodyTokens = defaultBodyTokens,
  }) {
    _reset();
    final head = _prefix('${senderName ?? ''}\n$subject', headChars);
    _add(tokenizer.encode(head, maxTokens: headTokens));
    final text = _prefix(body, bodyTokens * bodyCharsPerToken);
    _add(tokenizer.encode(text, maxTokens: bodyTokens));
    return _result();
  }

  /// The first [codePoints] code points of [s].
  static String _prefix(String s, int codePoints) {
    if (s.length <= codePoints) return s;
    var i = 0;
    var n = 0;
    while (i < s.length && n < codePoints) {
      final c = s.codeUnitAt(i);
      i += (c >= 0xd800 && c < 0xdc00 && i + 1 < s.length) ? 2 : 1;
      n++;
    }
    return s.substring(0, i);
  }
}
