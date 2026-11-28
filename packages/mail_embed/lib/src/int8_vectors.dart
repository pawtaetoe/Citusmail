// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:math' as math;
import 'dart:typed_data';

/// Vectors stored as one signed byte per dimension (256 bytes for the
/// model's 256): what is kept per email, and what the head and the
/// nearest-neighbour search read, with sums in plain integers.
abstract final class Int8Vectors {
  /// [v] (length one) as bytes: each value times 127 over the largest.
  /// The scale is not kept; cosines do not need it.
  static Int8List quantize(Float32List v) {
    var max = 0.0;
    for (final x in v) {
      final a = x.abs();
      if (a > max) max = a;
    }
    final out = Int8List(v.length);
    if (max == 0) return out;
    final s = 127 / max;
    for (var i = 0; i < v.length; i++) {
      out[i] = (v[i] * s).round();
    }
    return out;
  }

  static int dot(Int8List a, Int8List b) {
    var sum = 0;
    for (var i = 0; i < a.length; i++) {
      sum += a[i] * b[i];
    }
    return sum;
  }

  static double cosine(Int8List a, Int8List b) {
    final aa = dot(a, a);
    final bb = dot(b, b);
    if (aa == 0 || bb == 0) return 0;
    return dot(a, b) / math.sqrt(aa * bb);
  }
}

/// A softmax regression over an int8 email vector: one int8 row and a
/// scale per class, and a bias. About 3 KB for 12 classes.
final class Int8Head {
  Int8Head(this.weights, this.scales, this.biases)
    : classes = biases.length,
      dim = weights.length ~/ biases.length;

  final Int8List weights;
  final Float32List scales;
  final Float32List biases;
  final int classes;
  final int dim;

  /// The chance of each class for the email vector [x].
  Float64List classify(Int8List x) {
    final norm = Int8Vectors.dot(x, x);
    final inv = norm == 0 ? 0.0 : 1 / math.sqrt(norm.toDouble());
    final z = Float64List(classes);
    var max = -double.infinity;
    for (var c = 0; c < classes; c++) {
      var sum = 0;
      final base = c * dim;
      for (var i = 0; i < dim; i++) {
        sum += weights[base + i] * x[i];
      }
      z[c] = sum * scales[c] * inv + biases[c];
      if (z[c] > max) max = z[c];
    }
    var total = 0.0;
    for (var c = 0; c < classes; c++) {
      z[c] = math.exp(z[c] - max);
      total += z[c];
    }
    for (var c = 0; c < classes; c++) {
      z[c] /= total;
    }
    return z;
  }
}

/// The user's corrections, as stored email vectors with what the user
/// said each is, searched by brute force: a few hundred vectors take
/// microseconds.
final class Int8Neighbours {
  Int8Neighbours(this.dim);

  final int dim;
  Int8List _vectors = Int8List(0);
  Int32List _norms = Int32List(0);
  final _labels = <int>[];

  int get length => _labels.length;

  void add(Int8List v, int label) {
    final n = _labels.length;
    if ((n + 1) * dim > _vectors.length) {
      final grown = Int8List(math.max(16, n * 2) * dim)
        ..setRange(0, n * dim, _vectors);
      _vectors = grown;
      _norms = Int32List(grown.length ~/ dim)..setRange(0, n, _norms);
    }
    _vectors.setRange(n * dim, (n + 1) * dim, v);
    _norms[n] = Int8Vectors.dot(v, v);
    _labels.add(label);
  }

  /// The [k] nearest stored vectors to [q], nearest first: their labels
  /// and cosines.
  List<({int label, double cosine})> nearest(Int8List q, {int k = 3}) {
    final qq = Int8Vectors.dot(q, q);
    if (qq == 0) return const [];
    final best = <({int label, double cosine})>[];
    for (var n = 0; n < _labels.length; n++) {
      var sum = 0;
      final base = n * dim;
      for (var i = 0; i < dim; i++) {
        sum += _vectors[base + i] * q[i];
      }
      final nn = _norms[n];
      if (nn == 0) continue;
      final c = sum / math.sqrt(qq * nn.toDouble());
      if (best.length < k || c > best.last.cosine) {
        best.add((label: _labels[n], cosine: c));
        best.sort((a, b) => b.cosine.compareTo(a.cosine));
        if (best.length > k) best.removeLast();
      }
    }
    return best;
  }
}
