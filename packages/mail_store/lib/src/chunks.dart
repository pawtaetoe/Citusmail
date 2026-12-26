// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// List values bound per statement (SQLite limits bound values).
const maxBoundValues = 500;

// Parts of [list] in order, each of [size] items; the last may be shorter.
Iterable<List<T>> chunks<T>(List<T> list, int size) sync* {
  for (var i = 0; i < list.length; i += size) {
    yield list.sublist(i, (i + size).clamp(0, list.length));
  }
}
