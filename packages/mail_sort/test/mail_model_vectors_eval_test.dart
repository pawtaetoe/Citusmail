// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

/// [MailModel] with each email's vector from the bundled embedding
/// (app/assets/models/), against the same model without vectors (as
/// before 0.6.8, and still for mail not embedded yet), on mail the
/// trainer never sees: the English, German and French held-out mail of
/// mail_model_eval_test.dart (fixtures, the classifier evaluation, the
/// held-out set) and the multilingual held-out set (Chinese, Japanese,
/// Spanish, Malay, French, German). Accuracy and macro-F1 are over the
/// six kinds (none, subscription, delivery, booking, account,
/// appointment; promotions count as none), by the most likely class. The
/// table is printed (run with `--reporter expanded`); the vectors must
/// not do worse on the English set and must do better on the
/// multilingual one.
library;

import 'dart:typed_data';

import 'package:mail_embed/mail_embed.dart';
import 'package:mail_sort/mail_sort.dart';
import 'package:test/test.dart';

import '../tool/mail_model/trainer.dart' show bundledEmbedder, vectorsOf;
import 'mail_model_eval_test.dart' show evalMail, fixtureMail;
import 'mail_model_heldout.dart';
import 'mail_model_multilingual_heldout.dart';

typedef _Scores = ({
  double accuracy,
  double macroF1,
  int typed,
  int typedRight,
  double bookingPrecision,
  double bookingRecall,
  int noneAsBooking,
  int none,
});

String _truth(Labelled m) => m.kind?.name ?? 'none';

String _guess(MailPrediction p) => p.best.kind?.name ?? 'none';

_Scores _score(List<Labelled> mail, List<MailPrediction> p) {
  final classes = {
    for (final m in mail) _truth(m),
    for (final x in p) _guess(x),
  };
  var right = 0;
  var f1 = 0.0;
  for (final (i, m) in mail.indexed) {
    if (_truth(m) == _guess(p[i])) right++;
  }
  for (final c in classes) {
    var tp = 0, fp = 0, fn = 0;
    for (final (i, m) in mail.indexed) {
      final t = _truth(m) == c;
      final g = _guess(p[i]) == c;
      if (t && g) tp++;
      if (!t && g) fp++;
      if (t && !g) fn++;
    }
    f1 += tp == 0 ? 0 : 2 * tp / (2 * tp + fp + fn);
  }
  var typed = 0, typedRight = 0;
  var btp = 0, bfp = 0, bfn = 0, noneAsBooking = 0, none = 0;
  final threshold = MailModel.thresholds[MailKind.booking]!;
  for (final (i, m) in mail.indexed) {
    if (m.type != null) {
      typed++;
      if (p[i].bookingType == m.type) typedRight++;
    }
    final booking = m.kind == MailKind.booking;
    final picked = p[i].of(MailKind.booking) >= threshold;
    if (booking && picked) btp++;
    if (!booking && picked) bfp++;
    if (booking && !picked) bfn++;
    if (m.kind == null) {
      none++;
      if (picked) noneAsBooking++;
    }
  }
  return (
    accuracy: right / mail.length,
    macroF1: f1 / classes.length,
    typed: typed,
    typedRight: typedRight,
    bookingPrecision: btp + bfp == 0 ? 1 : btp / (btp + bfp),
    bookingRecall: btp + bfn == 0 ? 1 : btp / (btp + bfn),
    noneAsBooking: noneAsBooking,
    none: none,
  );
}

String _row(String name, _Scores s) =>
    '${name.padRight(26)} ${s.accuracy.toStringAsFixed(3)} / '
    '${s.macroF1.toStringAsFixed(3)}   type ${s.typedRight}/${s.typed}   '
    'bookings at 0.8 P ${s.bookingPrecision.toStringAsFixed(2)} '
    'R ${s.bookingRecall.toStringAsFixed(2)}   none read as bookings '
    '${s.noneAsBooking}/${s.none}';

void main() {
  final embedder = bundledEmbedder();
  final english = [...fixtureMail(), ...evalMail(), ...heldOut];
  final multilingual = [for (final l in multilingualHeldOut.values) ...l];
  final model = MailModel.standard;
  final plain = model.withoutVectors;

  List<MailSample> withVectors(List<Labelled> mail) {
    final samples = [for (final m in mail) m.sample];
    final vectors = vectorsOf(samples, embedder);
    return [for (final (i, s) in samples.indexed) s.withEmbedding(vectors[i])];
  }

  final englishVectors = withVectors(english);
  final multilingualVectors = withVectors(multilingual);

  _Scores before(List<Labelled> mail) =>
      _score(mail, [for (final m in mail) plain.classify(m.sample)]);
  _Scores after(List<Labelled> mail, List<MailSample> samples) =>
      _score(mail, [for (final s in samples) model.classify(s)]);

  test('the vectors are read only when they are the bundled model\'s', () {
    expect(MailModel.embeddingTag, embeddingTag(embedder.asset));
    expect(model.readsVector(englishVectors.first), isTrue);
    expect(model.readsVector(english.first.sample), isFalse);
    expect(
      model.readsVector(english.first.sample.withEmbedding(Int8List(12))),
      isFalse,
      reason: 'another length',
    );
    // Without a vector, exactly the model as before.
    for (final m in english.take(20)) {
      expect(
        model.classify(m.sample).toString(),
        plain.classify(m.sample).toString(),
      );
    }
  });

  test('evaluation: without and with vectors', () {
    final en0 = before(english);
    final en1 = after(english, englishVectors);
    final ml0 = before(multilingual);
    final ml1 = after(multilingual, multilingualVectors);
    final out = StringBuffer()
      ..writeln('accuracy / macro-F1 over the six kinds')
      ..writeln('English, German, French held-out (${english.length}):')
      ..writeln(_row('  without vectors', en0))
      ..writeln(_row('  with vectors', en1))
      ..writeln('Multilingual held-out (${multilingual.length}):')
      ..writeln(_row('  without vectors', ml0))
      ..writeln(_row('  with vectors', ml1))
      ..writeln('By language, accuracy without, then with vectors:');
    for (final MapEntry(key: lang, value: mail)
        in multilingualHeldOut.entries) {
      final a = before(mail).accuracy;
      final b = after(mail, withVectors(mail)).accuracy;
      out.writeln('  $lang ${a.toStringAsFixed(2)} -> ${b.toStringAsFixed(2)}');
    }
    // ignore: avoid_print
    print(out);

    // Not worse on the English set; better on the multilingual one.
    expect(en1.accuracy, greaterThanOrEqualTo(en0.accuracy));
    expect(en1.macroF1, greaterThanOrEqualTo(en0.macroF1 - 0.005));
    expect(ml1.accuracy, greaterThan(ml0.accuracy + 0.05));
    expect(ml1.macroF1, greaterThan(ml0.macroF1 + 0.05));
    // Bookings at the app's threshold: found far more often in other
    // languages, and look-alikes are not read as bookings.
    expect(ml1.bookingRecall, greaterThan(ml0.bookingRecall));
    expect(ml1.bookingPrecision, greaterThanOrEqualTo(0.9));
    expect(en1.bookingPrecision, greaterThanOrEqualTo(0.9));
  });
}
