// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// The first [length] code units of [text], one fewer before half a pair.
String cutText(String text, int length) {
  if (text.length <= length) return text;
  final splits = length > 0 && text.codeUnitAt(length - 1) & 0xFC00 == 0xD800;
  return text.substring(0, splits ? length - 1 : length);
}

// [text] with each lone surrogate as U+FFFD, so Flutter can show the rest.
String wellFormedText(String text) => String.fromCharCodes(
  text.runes.map((r) => r & 0xFFFFF800 == 0xD800 ? 0xFFFD : r),
);
