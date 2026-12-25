// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

/// Stalls a busy machine may cause in one timed run.
const allowedStalls = 3;

/// The longest of [times] after the [allowedStalls] longest.
/// A step that is too big is slow every time, not only a few times.
Duration longestButStalls(List<Duration> times) {
  final sorted = [...times]..sort((a, b) => b.compareTo(a));
  return sorted[allowedStalls];
}
