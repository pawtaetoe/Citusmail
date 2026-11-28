// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:math' as math;
import 'dart:typed_data';

/// One email the user corrected, as kept: what they said of it
/// ([rejected]: "Not a ..."; else "List again"), its sender's registrable
/// domain and its vector from the on-device embedding.
typedef CorrectedEmail = ({bool rejected, String? domain, Int8List vector});

/// "Not a ..." for emails like the ones the user corrected, judged by
/// nearest neighbour over the corrected emails' vectors: an email is
/// like a rejected one when it is from the same sender's domain and its
/// vector's cosine with it is at least [sameDomain], or, from anyone, at
/// least [anyDomain]. An email at least as close to one the user listed
/// again is not.
///
/// In the trial (docs/embedding-spike.md) this told a sender's promotions
/// from the same sender's bookings, where "same domain" alone caught
/// both: precision 0.84 -> 1.00 at 0.7, with no booking wrongly caught.
/// Brute force: a few hundred corrections take about a millisecond per
/// email on a slow phone.
final class CorrectionNeighbours {
  CorrectionNeighbours(Iterable<CorrectedEmail> corrected)
    : _emails = [
        for (final e in corrected)
          if (_norm(e.vector) > 0)
            (
              rejected: e.rejected,
              domain: e.domain?.toLowerCase(),
              vector: e.vector,
              norm: math.sqrt(_norm(e.vector).toDouble()),
            ),
      ];

  /// The cosine for an email from the same domain as a rejected one.
  static const sameDomain = 0.6;

  /// The cosine for an email from any sender.
  static const anyDomain = 0.7;

  final List<({bool rejected, String? domain, Int8List vector, double norm})>
  _emails;

  /// Whether any rejected email is kept.
  bool get hasRejected => _emails.any((e) => e.rejected);

  /// Whether the email with [vector] from [domain] is like one the user
  /// said is not one (and not as like one they listed again).
  bool rejects(Int8List vector, String? domain) {
    final qq = _norm(vector);
    if (qq == 0) return false;
    final q = math.sqrt(qq.toDouble());
    final from = domain?.toLowerCase();
    var rejected = -1.0;
    var kept = -1.0;
    for (final e in _emails) {
      if (e.vector.length != vector.length) continue;
      var dot = 0;
      for (var i = 0; i < vector.length; i++) {
        dot += vector[i] * e.vector[i];
      }
      final cosine = dot / (q * e.norm);
      final near =
          cosine >= anyDomain ||
          (cosine >= sameDomain && from != null && e.domain == from);
      if (!near) continue;
      if (e.rejected) {
        if (cosine > rejected) rejected = cosine;
      } else if (cosine > kept) {
        kept = cosine;
      }
    }
    return rejected >= 0 && rejected > kept;
  }

  static int _norm(Int8List v) {
    var sum = 0;
    for (final x in v) {
      sum += x * x;
    }
    return sum;
  }
}
