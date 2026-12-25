// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

/// The sender's domain as `messages.from_domain_reversed` stores it.
abstract final class SenderDomain {
  /// [domain] reversed with a dot in front: `shop.example` is
  /// `elpmaxe.pohs.`, so its subdomains share the prefix.
  static String reversed(String domain) =>
      String.fromCharCodes('.$domain'.runes.toList().reversed);

  /// The `[from, to)` range of reversed domains holding [domain] and its
  /// subdomains: everything after `elpmaxe.pohs.` and before
  /// `elpmaxe.pohs/` ('/' sorts right after '.').
  static List<String> range(String domain) {
    final from = reversed(domain);
    return [from, '${from.substring(0, from.length - 1)}/'];
  }
}
