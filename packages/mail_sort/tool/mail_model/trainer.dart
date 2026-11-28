// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

/// Trains [MailModel] on the synthetic mail and writes its weights as a
/// Dart file. Deterministic: the same data and seed give the same file,
/// byte for byte (no `dart:math` `Random` or `exp`).
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:mail_embed/mail_embed.dart';
import 'package:mail_sort/mail_sort.dart';

import 'rng.dart';
import 'synthetic_mail.dart';
import 'synthetic_multilingual.dart';

/// Where the weights go, from the package's folder.
const generatedPath = 'lib/src/generated/mail_model_weights.g.dart';

/// Where the weights of the model that reads vectors go.
const generatedVectorPath =
    'lib/src/generated/mail_model_vector_weights.g.dart';

/// The bundled embedding, from the package's folder.
const embeddingAssetPath = '../../app/assets/models/mail-embed-54k-256d.bin';

/// How it learns.
const epochs = 14;
const learningRate = 0.4;
const l2 = 2e-6;

/// The length the vector's numbers are trained at, against the hashed
/// features' length one: with AdaGrad, about how much faster their
/// weights learn. Chosen among 0.5, 1, 1.5 and 2 on the held-out sets
/// (test/mail_model_vectors_eval_test.dart), where 2 was best on the
/// English set and near the best on the multilingual one.
const vectorScale = 2.0;

final class TrainedModel {
  TrainedModel(
    this.weights,
    this.scales,
    this.biases,
    this.examples, {
    this.dense,
    this.denseScales,
  });

  /// Bucket-major: [MailClass.values.length] per bucket.
  final Int8List weights;
  final Float64List scales;
  final Float64List biases;
  final int examples;

  /// For the model that reads vectors: dimension-major, a scale per
  /// class.
  final Int8List? dense;
  final Float64List? denseScales;
}

/// Each email's vector as the app stores it: the bundled embedding of
/// its sender's name, subject and text (sample.embedding when it has one).
List<Int8List> vectorsOf(List<MailSample> samples, MailEmbedder embedder) => [
  for (final s in samples)
    s.embedding ??
        embedder.embedStored(
          senderName: s.senderName,
          subject: s.subject,
          body: s.text,
        ),
];

/// The bundled embedding, read from the app's assets.
MailEmbedder bundledEmbedder() => MailEmbedder(
  EmbeddingAsset.fromBytes(File(embeddingAssetPath).readAsBytesSync()),
);

/// A softmax regression over [data], with AdaGrad and a little L2, the
/// classes weighted so that none dominates; then quantized to int8 with
/// a scale per class. With [vectors] (one per email), their 256 numbers
/// (scaled to length one) are features too, with weights of their own.
TrainedModel train(
  List<SynthMail> data, {
  int seed = trainingSeed,
  List<Int8List>? vectors,
  double vectorScale = vectorScale,
}) {
  final k = MailClass.values.length;
  const buckets = MailModelFeatures.buckets;
  final dim = vectors == null ? 0 : vectors.first.length;
  final dense = vectors == null
      ? const <Float64List>[]
      : [
          for (final q in vectors)
            () {
              var norm = 0;
              for (final v in q) {
                norm += v * v;
              }
              final inv = norm == 0 ? 0.0 : vectorScale / math.sqrt(norm);
              return Float64List.fromList([for (final v in q) v * inv]);
            }(),
        ];
  final wd = Float64List(dim * k);
  final gd = Float64List(dim * k);
  final xs = [for (final m in data) MailModelFeatures.of(m.sample)];
  final ys = [for (final m in data) m.label.index];
  final counts = List.filled(k, 0);
  for (final y in ys) {
    counts[y]++;
  }
  final classWeight = [
    for (final n in counts) n == 0 ? 0.0 : math.sqrt(data.length / (k * n)),
  ];
  final w = Float64List(buckets * k);
  final g = Float64List(buckets * k);
  final bias = Float64List(k);
  final gBias = Float64List(k);
  final z = Float64List(k);
  const eps = 1e-8;
  final r = Rng(seed);
  final order = List.generate(data.length, (i) => i);
  for (var epoch = 0; epoch < epochs; epoch++) {
    for (final i in r.shuffled(order)) {
      final x = xs[i];
      for (var c = 0; c < k; c++) {
        z[c] = bias[c];
      }
      for (var j = 0; j < x.length; j++) {
        final base = x.buckets[j] * k;
        final v = x.values[j];
        for (var c = 0; c < k; c++) {
          z[c] += v * w[base + c];
        }
      }
      if (dim > 0) {
        final e = dense[i];
        for (var j = 0; j < dim; j++) {
          final v = e[j];
          final base = j * k;
          for (var c = 0; c < k; c++) {
            z[c] += v * wd[base + c];
          }
        }
      }
      var max = z[0];
      for (var c = 1; c < k; c++) {
        if (z[c] > max) max = z[c];
      }
      var sum = 0.0;
      for (var c = 0; c < k; c++) {
        z[c] = exactExp(z[c] - max);
        sum += z[c];
      }
      final cw = classWeight[ys[i]];
      for (var c = 0; c < k; c++) {
        // The gradient of the loss in each class's score.
        z[c] = cw * (z[c] / sum - (c == ys[i] ? 1 : 0));
      }
      for (var j = 0; j < x.length; j++) {
        final base = x.buckets[j] * k;
        final v = x.values[j];
        for (var c = 0; c < k; c++) {
          final at = base + c;
          final grad = z[c] * v + l2 * w[at];
          g[at] += grad * grad;
          w[at] -= learningRate * grad / math.sqrt(g[at] + eps);
        }
      }
      if (dim > 0) {
        final e = dense[i];
        for (var j = 0; j < dim; j++) {
          final v = e[j];
          final base = j * k;
          for (var c = 0; c < k; c++) {
            final at = base + c;
            final grad = z[c] * v + l2 * wd[at];
            gd[at] += grad * grad;
            wd[at] -= learningRate * grad / math.sqrt(gd[at] + eps);
          }
        }
      }
      for (var c = 0; c < k; c++) {
        gBias[c] += z[c] * z[c];
        bias[c] -= learningRate * z[c] / math.sqrt(gBias[c] + eps);
      }
    }
  }
  final scales = Float64List(k);
  for (var c = 0; c < k; c++) {
    var max = 0.0;
    for (var b = 0; b < buckets; b++) {
      final v = w[b * k + c].abs();
      if (v > max) max = v;
    }
    scales[c] = _round(max == 0 ? 1 : max / 127);
  }
  final q = Int8List(buckets * k);
  for (var b = 0; b < buckets; b++) {
    for (var c = 0; c < k; c++) {
      q[b * k + c] = (w[b * k + c] / scales[c]).round().clamp(-127, 127);
    }
  }
  Int8List? qd;
  Float64List? denseScales;
  if (dim > 0) {
    denseScales = Float64List(k);
    qd = Int8List(dim * k);
    // The device scales the vector to length one: the scale it was
    // trained at goes into the weights.
    for (var j = 0; j < wd.length; j++) {
      wd[j] *= vectorScale;
    }
    for (var c = 0; c < k; c++) {
      var max = 0.0;
      for (var j = 0; j < dim; j++) {
        final v = wd[j * k + c].abs();
        if (v > max) max = v;
      }
      denseScales[c] = _round(max == 0 ? 1 : max / 127);
    }
    for (var j = 0; j < dim; j++) {
      for (var c = 0; c < k; c++) {
        qd[j * k + c] = (wd[j * k + c] / denseScales[c]).round().clamp(
          -127,
          127,
        );
      }
    }
  }
  return TrainedModel(
    q,
    scales,
    Float64List.fromList([for (final v in bias) _round(v)]),
    data.length,
    dense: qd,
    denseScales: denseScales,
  );
}

/// [v] as it is written in the generated file, and so read back.
double _round(double v) => double.parse(v.toStringAsPrecision(9));

/// The generated Dart file for [model].
String generatedSource(TrainedModel model, {int seed = trainingSeed}) {
  final bytes = MailModel.encodeWeights(
    model.weights,
    buckets: MailModelFeatures.buckets,
    classes: MailClass.values.length,
  );
  final encoded = base64.encode(bytes);
  const chunk = 72;
  final out = StringBuffer()
    ..writeln('// GENERATED by tool/train_mail_model.dart; do not edit.')
    ..writeln('//')
    ..writeln(
      '// Trained on ${model.examples} synthetic emails '
      '(tool/mail_model/), seed $seed:',
    )
    ..writeln("// made up, never anyone's real mail.")
    ..writeln(
      '// This Source Code Form is subject to the terms of the Mozilla Public',
    )
    ..writeln(
      '// License, v. 2.0. If a copy of the MPL was not distributed with this',
    )
    ..writeln('// file, You can obtain one at https://mozilla.org/MPL/2.0/.')
    ..writeln()
    ..writeln('/// The features the weights are for ([MailModelFeatures]).')
    ..writeln('const mailModelFeatureVersion = ${MailModelFeatures.version};')
    ..writeln('const mailModelBuckets = ${MailModelFeatures.buckets};')
    ..writeln()
    ..writeln('/// The classes, in the order of the weights.')
    ..writeln('const mailModelClasses = [');
  for (final c in MailClass.values) {
    out.writeln("  '${c.name}',");
  }
  out
    ..writeln('];')
    ..writeln()
    ..writeln('/// Each class\'s bias.')
    ..writeln('const mailModelBiases = <double>[');
  for (final v in model.biases) {
    out.writeln('  ${v.toStringAsPrecision(9)},');
  }
  out
    ..writeln('];')
    ..writeln()
    ..writeln('/// Each class\'s weight per unit of int8.')
    ..writeln('const mailModelScales = <double>[');
  for (final v in model.scales) {
    out.writeln('  ${v.toStringAsPrecision(9)},');
  }
  out
    ..writeln('];')
    ..writeln()
    ..writeln(
      '/// Base64: a bitmap of the buckets with weights, then one signed',
    )
    ..writeln('/// byte per class for each (${bytes.length} bytes).')
    ..writeln('const mailModelWeights = [');
  for (var i = 0; i < encoded.length; i += chunk) {
    final end = math.min(i + chunk, encoded.length);
    out.writeln("  '${encoded.substring(i, end)}',");
  }
  out.writeln('];');
  return out.toString();
}

/// The generated Dart file of the model that reads vectors made with
/// [tag].
String generatedVectorSource(
  TrainedModel model, {
  required String tag,
  int seed = trainingSeed,
}) {
  final hashed = base64.encode(
    MailModel.encodeWeights(
      model.weights,
      buckets: MailModelFeatures.buckets,
      classes: MailClass.values.length,
    ),
  );
  final dense = base64.encode(
    Uint8List.fromList([for (final v in model.dense!) v & 0xff]),
  );
  const chunk = 72;
  final out = StringBuffer()
    ..writeln('// GENERATED by tool/train_mail_model.dart; do not edit.')
    ..writeln('//')
    ..writeln(
      '// Trained on ${model.examples} synthetic emails '
      '(tool/mail_model/, the multilingual',
    )
    ..writeln(
      "// ones too), seed $seed, with their vectors: made up, never anyone's",
    )
    ..writeln('// real mail.')
    ..writeln(
      '// This Source Code Form is subject to the terms of the Mozilla Public',
    )
    ..writeln(
      '// License, v. 2.0. If a copy of the MPL was not distributed with this',
    )
    ..writeln('// file, You can obtain one at https://mozilla.org/MPL/2.0/.')
    ..writeln()
    ..writeln('/// The features the weights are for ([MailModelFeatures]).')
    ..writeln('const mailModelFeatureVersion = ${MailModelFeatures.version};')
    ..writeln('const mailModelBuckets = ${MailModelFeatures.buckets};')
    ..writeln()
    ..writeln('/// The embedding whose vectors it reads, and their length.')
    ..writeln("const mailModelEmbeddingTag = '$tag';")
    ..writeln(
      'const mailModelEmbeddingDim = ${model.dense!.length ~/ MailClass.values.length};',
    )
    ..writeln()
    ..writeln('/// The classes, in the order of the weights.')
    ..writeln('const mailModelClasses = [');
  for (final c in MailClass.values) {
    out.writeln("  '${c.name}',");
  }
  void doubles(String name, String doc, List<double> values) {
    out
      ..writeln('];')
      ..writeln()
      ..writeln('/// $doc')
      ..writeln('const $name = <double>[');
    for (final v in values) {
      out.writeln('  ${v.toStringAsPrecision(9)},');
    }
  }

  void chunks(String name, String doc, String encoded) {
    out
      ..writeln('];')
      ..writeln()
      ..writeln(doc)
      ..writeln('const $name = [');
    for (var i = 0; i < encoded.length; i += chunk) {
      final end = math.min(i + chunk, encoded.length);
      out.writeln("  '${encoded.substring(i, end)}',");
    }
  }

  doubles('mailModelVectorBiases', "Each class's bias.", model.biases);
  doubles(
    'mailModelVectorScales',
    "Each class's weight per unit of int8, for the hashed features.",
    model.scales,
  );
  doubles(
    'mailModelVectorDenseScales',
    "Each class's weight per unit of int8, for the vector's numbers.",
    model.denseScales!,
  );
  chunks(
    'mailModelVectorWeights',
    '/// Base64: a bitmap of the buckets with weights, then one signed\n'
        '/// byte per class for each.',
    hashed,
  );
  chunks(
    'mailModelVectorDense',
    "/// Base64: one signed byte per class for each of the vector's numbers.",
    dense,
  );
  out.writeln('];');
  return out.toString();
}

/// The training mail of the model that reads vectors: the synthetic mail
/// and the multilingual mail.
List<SynthMail> vectorTrainingMail() => [
  ...syntheticMail(),
  ...multilingualMail(),
];

/// Trains on the synthetic mail and gives the generated file.
String trainAndGenerate() => generatedSource(train(syntheticMail()));

/// Trains the model that reads vectors and gives its generated file.
String trainAndGenerateVectors([MailEmbedder? embedder]) {
  final e = embedder ?? bundledEmbedder();
  final data = vectorTrainingMail();
  return generatedVectorSource(
    train(data, vectors: vectorsOf([for (final m in data) m.sample], e)),
    tag: embeddingTag(e.asset),
  );
}
