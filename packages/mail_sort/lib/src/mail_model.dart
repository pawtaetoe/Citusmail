// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'generated/mail_model_vector_weights.g.dart' as trained_vectors;
import 'generated/mail_model_weights.g.dart' as trained;
import 'mail_learning.dart';
import 'mail_model_features.dart';
import 'mail_types.dart';

/// What kind of booking an email is about.
enum BookingType { flight, train, stay, event, restaurant, car }

/// What [MailModel] tells apart: the [MailKind]s, bookings by type, and
/// two kinds of everything else (promotions, and the rest).
enum MailClass {
  /// None of them: mail from people, newsletters, statements, visas...
  none(),

  /// Promotions and deals ("Save 30% on trains"): never a booking.
  marketing(),
  subscription(MailKind.subscription),
  delivery(MailKind.delivery),
  flight(MailKind.booking, BookingType.flight),

  /// A train, bus or coach ticket.
  train(MailKind.booking, BookingType.train),
  stay(MailKind.booking, BookingType.stay),
  event(MailKind.booking, BookingType.event),
  restaurant(MailKind.booking, BookingType.restaurant),
  car(MailKind.booking, BookingType.car),
  account(MailKind.account),
  appointment(MailKind.appointment);

  const MailClass([this.kind, this.booking]);

  /// What the app finds in mail of this class, if anything.
  final MailKind? kind;

  /// For a booking, its type.
  final BookingType? booking;

  static MailClass? named(String name) =>
      values.where((c) => c.name == name).firstOrNull;
}

/// How likely an email is to be each [MailClass]; the chances add up to
/// one.
final class MailPrediction {
  MailPrediction._(this._p);

  final Float64List _p;

  /// The chance it is a [c].
  double operator [](MailClass c) => _p[c.index];

  /// The chance it is a [kind] (for a booking: of any type).
  double of(MailKind kind) {
    var sum = 0.0;
    for (final c in MailClass.values) {
      if (c.kind == kind) sum += _p[c.index];
    }
    return sum;
  }

  /// The chance of each kind.
  Map<MailKind, double> get kinds => {
    for (final k in MailKind.values) k: of(k),
  };

  /// The most likely class.
  MailClass get best {
    var best = MailClass.none;
    for (final c in MailClass.values) {
      if (_p[c.index] > _p[best.index]) best = c;
    }
    return best;
  }

  /// The most likely type, were it a booking.
  BookingType get bookingType {
    MailClass? best;
    for (final c in MailClass.values) {
      if (c.booking == null) continue;
      if (best == null || _p[c.index] > _p[best.index]) best = c;
    }
    return best!.booking!;
  }

  @override
  String toString() => [
    for (final c in MailClass.values)
      if (_p[c.index] >= 0.01) '${c.name} ${_p[c.index].toStringAsFixed(2)}',
  ].join(', ');
}

/// One set of trained weights: the hashed features' (bucket-major, one
/// int8 per class) with a scale per class and the biases, and, for the
/// model that reads the embedding, its 256 dimensions' (dimension-major)
/// with their own scales.
final class _Weights {
  const _Weights(
    this.hashed,
    this.scales,
    this.biases, {
    this.dense,
    this.denseScales,
  });

  final Int8List hashed;
  final Float64List scales;
  final Float64List biases;
  final Int8List? dense;
  final Float64List? denseScales;
}

/// A small model of what an email is: a multinomial logistic regression
/// (softmax) over [MailModelFeatures], trained offline on synthetic mail
/// only (`tool/train_mail_model.dart`; never anyone's real mail) and
/// shipped as int8 weights with a scale per class. Pure Dart, on the
/// device; it reads an email in well under a millisecond and sends
/// nothing anywhere.
///
/// An email with its vector from the on-device embedding
/// ([MailSample.embedding], made with [embeddingTag]) is read by a
/// second set of weights, trained on the same features plus the vector's
/// 256 numbers, and on made-up mail in more languages (Chinese, Japanese,
/// Spanish, Malay): it tells what an email is in languages the other
/// features barely know. Without a vector (not made yet), the first set
/// reads it, exactly as before.
///
/// With [MailLearning], the user's own corrections shift it: "Not a
/// booking" makes emails like that one less likely to be bookings.
///
/// The finders do not use it yet; [thresholds] are where, on the
/// held-out evaluation, it is right often enough to add what the rules
/// miss.
final class MailModel {
  MailModel._(this._plain, this._vector, this._learning);

  /// The trained model, read once.
  static final MailModel standard = _load();

  /// The embedding the vectors must come from ([MailSample.embedding]);
  /// vectors made by another are not read.
  static const embeddingTag = trained_vectors.mailModelEmbeddingTag;

  /// The length of those vectors.
  static const embeddingDim = trained_vectors.mailModelEmbeddingDim;

  /// The chance above which, in the evaluation, an email of each kind
  /// the rules missed is worth listing.
  static const thresholds = {
    MailKind.subscription: 0.8,
    MailKind.delivery: 0.8,
    MailKind.booking: 0.8,
    MailKind.account: 0.9,
    MailKind.appointment: 0.9,
  };

  final _Weights _plain;
  final _Weights? _vector;
  final MailLearning? _learning;

  static final _classes = MailClass.values.length;

  /// This model with the user's corrections on top.
  MailModel withLearning(MailLearning? learning) =>
      MailModel._(_plain, _vector, learning);

  /// This model without the weights for vectors: every email is read by
  /// the other features alone (for the evaluation).
  MailModel get withoutVectors => MailModel._(_plain, null, _learning);

  /// The size of the shipped weights, in bytes.
  static int get shippedBytes =>
      trained.mailModelWeights.fold<int>(0, (n, s) => n + s.length) +
      trained_vectors.mailModelVectorWeights.fold<int>(
        0,
        (n, s) => n + s.length,
      ) +
      trained_vectors.mailModelVectorDense.fold<int>(0, (n, s) => n + s.length);

  /// Whether [sample] is read with its vector.
  bool readsVector(MailSample sample) =>
      _vector != null && sample.embedding?.length == embeddingDim;

  /// How likely [sample] is to be each class.
  MailPrediction classify(MailSample sample) {
    final x = MailModelFeatures.of(sample);
    final vector = readsVector(sample) ? sample.embedding : null;
    final w = vector == null ? _plain : _vector!;
    final z = Float64List(_classes);
    for (var i = 0; i < x.length; i++) {
      final base = x.buckets[i] * _classes;
      final v = x.values[i];
      for (var c = 0; c < _classes; c++) {
        z[c] += v * w.hashed[base + c];
      }
    }
    for (var c = 0; c < _classes; c++) {
      z[c] = z[c] * w.scales[c] + w.biases[c];
    }
    if (vector != null) {
      final dense = w.dense!;
      final scales = w.denseScales!;
      var norm = 0;
      for (final q in vector) {
        norm += q * q;
      }
      if (norm > 0) {
        final inv = 1 / math.sqrt(norm);
        final sums = Float64List(_classes);
        for (var i = 0; i < vector.length; i++) {
          final q = vector[i];
          if (q == 0) continue;
          final base = i * _classes;
          for (var c = 0; c < _classes; c++) {
            sums[c] += q * dense[base + c];
          }
        }
        for (var c = 0; c < _classes; c++) {
          z[c] += sums[c] * inv * scales[c];
        }
      }
    }
    if (_learning case final learning? when !learning.isEmpty) {
      for (final kind in MailKind.values) {
        final shift = learning.adjustment(kind, sample, x);
        if (shift == 0) continue;
        for (final c in MailClass.values) {
          if (c.kind == kind) z[c.index] += shift;
        }
      }
    }
    return MailPrediction._(_softmax(z));
  }

  /// How likely [sample] is to be each kind.
  Map<MailKind, double> kindOf(MailSample sample) => classify(sample).kinds;

  /// Whether [sample] is a [kind], with at least [threshold] chance
  /// (by default the evaluated one, [thresholds]).
  bool isA(MailKind kind, MailSample sample, {double? threshold}) =>
      classify(sample).of(kind) >= (threshold ?? thresholds[kind]!);

  static Float64List _softmax(Float64List z) {
    var max = z[0];
    for (final v in z) {
      if (v > max) max = v;
    }
    var sum = 0.0;
    for (var i = 0; i < z.length; i++) {
      z[i] = math.exp(z[i] - max);
      sum += z[i];
    }
    for (var i = 0; i < z.length; i++) {
      z[i] /= sum;
    }
    return z;
  }

  static void _check(int version, int buckets, List<String> names) {
    if (version != MailModelFeatures.version ||
        buckets != MailModelFeatures.buckets) {
      throw StateError('The trained mail model is for other features.');
    }
    if (names.length != _classes ||
        [for (final (i, n) in names.indexed) MailClass.values[i].name == n]
            .contains(false)) {
      throw StateError('The trained mail model has other classes.');
    }
  }

  static MailModel _load() {
    _check(
      trained.mailModelFeatureVersion,
      trained.mailModelBuckets,
      trained.mailModelClasses,
    );
    _check(
      trained_vectors.mailModelFeatureVersion,
      trained_vectors.mailModelBuckets,
      trained_vectors.mailModelClasses,
    );
    final plain = _Weights(
      decodeWeights(
        base64.decode(trained.mailModelWeights.join()),
        buckets: MailModelFeatures.buckets,
        classes: _classes,
      ),
      Float64List.fromList(trained.mailModelScales),
      Float64List.fromList(trained.mailModelBiases),
    );
    final dense = base64.decode(trained_vectors.mailModelVectorDense.join());
    if (dense.length != embeddingDim * _classes) {
      throw const FormatException('Mail model weights have the wrong size.');
    }
    final vector = _Weights(
      decodeWeights(
        base64.decode(trained_vectors.mailModelVectorWeights.join()),
        buckets: MailModelFeatures.buckets,
        classes: _classes,
      ),
      Float64List.fromList(trained_vectors.mailModelVectorScales),
      Float64List.fromList(trained_vectors.mailModelVectorBiases),
      dense: Int8List.view(dense.buffer, dense.offsetInBytes, dense.length),
      denseScales: Float64List.fromList(
        trained_vectors.mailModelVectorDenseScales,
      ),
    );
    return MailModel._(plain, vector, null);
  }

  /// The weights from their stored form: a bitmap of the buckets that
  /// have any, then [classes] signed bytes for each of those.
  static Int8List decodeWeights(
    Uint8List bytes, {
    required int buckets,
    required int classes,
  }) {
    final out = Int8List(buckets * classes);
    final bitmap = buckets ~/ 8;
    var at = bitmap;
    for (var b = 0; b < buckets; b++) {
      if (bytes[b >> 3] & (1 << (b & 7)) == 0) continue;
      for (var c = 0; c < classes; c++) {
        final v = bytes[at++];
        out[b * classes + c] = v > 127 ? v - 256 : v;
      }
    }
    if (at != bytes.length) {
      throw const FormatException('Mail model weights have the wrong size.');
    }
    return out;
  }

  /// [weights] (bucket-major, [classes] per bucket) in their stored form.
  static Uint8List encodeWeights(
    Int8List weights, {
    required int buckets,
    required int classes,
  }) {
    final bitmap = Uint8List(buckets ~/ 8);
    final rows = <int>[];
    for (var b = 0; b < buckets; b++) {
      final row = weights.sublist(b * classes, (b + 1) * classes);
      if (row.every((v) => v == 0)) continue;
      bitmap[b >> 3] |= 1 << (b & 7);
      rows.addAll([for (final v in row) v & 0xff]);
    }
    return Uint8List.fromList([...bitmap, ...rows]);
  }
}
