// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// "Not a ..." judged by the corrected emails' vectors: an email is like a
// rejected one when it is from the same domain and its vector is close
// (cosine 0.6), or from anyone when very close (0.7); where there are no
// vectors, the classifier decides as before.

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:citusmail/src/features/inbox/state/corrections.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_protocol/mail_protocol.dart';
import 'package:mail_sort/mail_sort.dart';
import 'package:mail_store/mail_store.dart';

import 'support/test_app.dart';

/// A random direction.
Float64List _direction(int seed) {
  final r = math.Random(seed);
  return Float64List.fromList([
    for (var i = 0; i < 256; i++) r.nextDouble() - 0.5,
  ]);
}

/// A vector at about [cosine] from [base] (towards [other]), as int8.
Int8List _near(Float64List base, Float64List other, double cosine) {
  double dot(Float64List a, Float64List b) {
    var s = 0.0;
    for (var i = 0; i < a.length; i++) {
      s += a[i] * b[i];
    }
    return s;
  }

  final b = base.map((v) => v / math.sqrt(dot(base, base))).toList();
  // The part of [other] at right angles to [base].
  final d = dot(other, Float64List.fromList(b));
  final o = [for (var i = 0; i < 256; i++) other[i] - d * b[i]];
  final on = math.sqrt(o.fold(0.0, (s, v) => s + v * v));
  final sin = math.sqrt(1 - cosine * cosine);
  return Int8List.fromList([
    for (var i = 0; i < 256; i++)
      (100 * (cosine * b[i] + sin * o[i] / on)).round(),
  ]);
}

double _cos(Int8List a, Int8List b) {
  var ab = 0, aa = 0, bb = 0;
  for (var i = 0; i < a.length; i++) {
    ab += a[i] * b[i];
    aa += a[i] * a[i];
    bb += b[i] * b[i];
  }
  return ab / math.sqrt(aa * bb);
}

void main() {
  late TestApp app;
  late Corrections corrections;
  final promo = _direction(1);
  final noise = _direction(2);
  // The emails: what they are, their sender's domain and their vector.
  final emails = <String, (String, Int8List)>{
    'promo': ('carhire.example', _near(promo, noise, 1)),
    // The same firm's next promotion: close.
    'promo2': ('carhire.example', _near(promo, _direction(3), 0.85)),
    // The same firm's reservation: another kind of mail altogether.
    'booking': ('carhire.example', _near(promo, _direction(4), 0.2)),
    // Another firm's promotion, very like it.
    'other': ('rentals.example', _near(promo, _direction(5), 0.8)),
    // Another firm's mail, only somewhat like it.
    'otherFar': ('rentals.example', _near(promo, _direction(6), 0.65)),
    // The same firm's mail, somewhat like it.
    'sameFar': ('carhire.example', _near(promo, _direction(7), 0.65)),
  };
  final ids = <String, MessageId>{};

  setUp(() async {
    app = await TestApp.create();
    corrections = Corrections(app.store);
    final inbox = app.store.mailboxes.inbox(
      app.store.accounts.all().single.id,
    )!;
    final names = emails.keys.toList();
    final stored = app.store.messages.upsertSummaries(inbox.id, [
      for (final (i, name) in names.indexed)
        MessageSummary(
          uid: 500 + i,
          receivedAt: DateTime.utc(2026, 11, 1 + i),
          subject: 'Your rental at the airport: earn free days',
          snippet: 'Book your next car and earn free days',
          from: MailAddress(
            displayName: 'Car Hire',
            localPart: 'news',
            domain: emails[name]!.$1,
          ),
        ),
    ]);
    for (final (i, name) in names.indexed) {
      ids[name] = stored[i];
    }
    app.store.vectors.save([
      for (final name in names)
        (
          id: ids[name]!,
          model: MailModel.embeddingTag,
          fromBody: false,
          vector: emails[name]!.$2,
        ),
    ]);
  });
  tearDown(() => app.dispose());

  MailSample sample(String name) => mailSample(
    app.store.messages.byId(ids[name]!),
    domain: emails[name]!.$1,
    subject: 'Your rental at the airport: earn free days',
    text: 'Book your next car and earn free days',
  );

  Future<Set<String>> vetoed() => corrections.vetoed(MailKind.booking, {
    for (final name in emails.keys)
      if (name != 'promo') name: [sample(name)],
  });

  test('the vectors are as meant', () {
    final p = emails['promo']!.$2;
    expect(_cos(p, emails['promo2']!.$2), closeTo(0.85, 0.02));
    expect(_cos(p, emails['other']!.$2), closeTo(0.8, 0.02));
    expect(_cos(p, emails['otherFar']!.$2), closeTo(0.65, 0.02));
    expect(_cos(p, emails['booking']!.$2), lessThan(0.3));
  });

  test('without vectors: the classifier, by domain, as before', () async {
    app.store.database.execute('DELETE FROM message_vectors');
    corrections.rejected(MailKind.booking, [sample('promo')]);
    final out = await vetoed();
    // The same text from the same domain: the reservation goes too.
    expect(out, containsAll(['promo2', 'booking', 'sameFar']));
  });

  test('with vectors: same domain and close, or very close from anyone; '
      'never the same firm\'s other mail', () async {
    corrections.rejected(MailKind.booking, [sample('promo')]);
    expect(await vetoed(), {'promo2', 'other', 'sameFar'});
  });

  test('Undo takes the vector back too', () async {
    corrections.rejected(MailKind.booking, [sample('promo')]);
    corrections.rejected(MailKind.booking, [sample('promo')], undo: true);
    expect(
      app.store.vectors
          .learned(MailKind.booking.code, model: MailModel.embeddingTag)
          .vectors,
      isEmpty,
    );
    expect(await vetoed(), isEmpty);
  });

  test('an email listed again keeps the ones closer to it', () async {
    corrections.rejected(MailKind.booking, [sample('promo')]);
    corrections.kept(MailKind.booking, 'other', [sample('other')]);
    final out = await vetoed();
    expect(out, contains('promo2'));
    expect(out, isNot(contains('other')));
  });

  test(
    'corrections from before vectors still count, by the classifier',
    () async {
      // An older version's correction: in the classifier only.
      app.store.database.execute('DELETE FROM message_vectors');
      corrections.rejected(MailKind.booking, [sample('promo')]);
      app.store.vectors.forgetLearned();
      // The vectors are there now, and a new correction keeps one.
      app.store.vectors.save([
        for (final name in emails.keys)
          (
            id: ids[name]!,
            model: MailModel.embeddingTag,
            fromBody: false,
            vector: emails[name]!.$2,
          ),
      ]);
      corrections.rejected(MailKind.booking, [sample('other')]);
      expect(app.store.vectors.learnedBefore(MailKind.booking.code), isTrue);
      // The older correction still leaves out the reservation (by domain).
      expect(await vetoed(), contains('booking'));
    },
  );

  test('forgetting forgets the vectors too', () async {
    corrections.rejected(MailKind.booking, [sample('promo')]);
    corrections.forget();
    expect(app.store.vectors.hasLearned(MailKind.booking.code), isFalse);
    expect(await vetoed(), isEmpty);
  });

  test('the corrected emails\' vectors outlive the emails', () async {
    corrections.rejected(MailKind.booking, [sample('promo')]);
    app.store.database.execute('DELETE FROM messages WHERE id = ?', [
      ids['promo']!.value,
    ]);
    expect(await vetoed(), {'promo2', 'other', 'sameFar'});
  });
}
