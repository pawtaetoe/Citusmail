// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:mail_sort/mail_sort.dart';
import 'package:test/test.dart';

/// A vector at [cosine] from the first axis, in a plane of its own
/// (axis [other]).
Int8List _at(double cosine, {int other = 1}) {
  final v = Int8List(256);
  v[0] = (100 * cosine).round();
  v[other] = (100 * math.sqrt(1 - cosine * cosine)).round();
  return v;
}

void main() {
  final rejected = Int8List(256)..[0] = 100;

  CorrectionNeighbours of(List<CorrectedEmail> emails) =>
      CorrectionNeighbours(emails);

  test('same domain and cosine at least 0.6, or at least 0.7 from anyone', () {
    final n = of([(rejected: true, domain: 'Shop.example', vector: rejected)]);
    expect(n.hasRejected, isTrue);
    expect(n.rejects(_at(0.65), 'shop.example'), isTrue);
    expect(n.rejects(_at(0.55), 'shop.example'), isFalse);
    expect(n.rejects(_at(0.65), 'other.example'), isFalse);
    expect(n.rejects(_at(0.75), 'other.example'), isTrue);
    expect(n.rejects(_at(0.75), null), isTrue);
    expect(n.rejects(Int8List(256), 'shop.example'), isFalse);
    expect(n.rejects(Int8List(12), 'shop.example'), isFalse);
  });

  test('an email at least as close to one listed again is not rejected', () {
    final n = of([
      (rejected: true, domain: 'shop.example', vector: rejected),
      (rejected: false, domain: 'shop.example', vector: _at(0.8, other: 2)),
    ]);
    // Close to the rejected one, far from the kept one.
    expect(n.rejects(_at(0.95), 'shop.example'), isTrue);
    // Closer to the kept one.
    expect(n.rejects(_at(0.8, other: 2), 'shop.example'), isFalse);
  });

  test('nothing rejected, nothing left out', () {
    final n = of([(rejected: false, domain: 'a.example', vector: rejected)]);
    expect(n.hasRejected, isFalse);
    expect(n.rejects(rejected, 'a.example'), isFalse);
  });
}
