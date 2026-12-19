// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

/// Which way a block of text runs. Null where a block has one means it
/// has no letters to tell by: it follows the app's direction.
enum WritingDirection {
  ltr,
  rtl;

  /// An HTML `dir` value: `rtl` or `ltr`; null for `auto`, anything else
  /// or none.
  static WritingDirection? fromHtml(String? value) =>
      switch (value?.trim().toLowerCase()) {
        'rtl' => rtl,
        'ltr' => ltr,
        _ => null,
      };

  /// The direction of the first letter in [text] (the Unicode "first
  /// strong character" rule): Hebrew, Arabic and other right-to-left
  /// scripts give [rtl], other letters [ltr]. Null when there is no
  /// letter (digits, punctuation, emoji only). Stops at the first letter,
  /// so it is cheap on long text.
  static WritingDirection? firstStrong(String text) {
    for (final rune in text.runes) {
      if (_isRtl(rune)) return rtl;
      if (_isLtr(rune)) return ltr;
    }
    return null;
  }

  /// Letters of right-to-left scripts (marks and digits inside these
  /// blocks are neutral, so they are left out).
  static bool _isRtl(int c) =>
      (c >= 0x05D0 && c <= 0x05F4) || // Hebrew letters
      (c >= 0x0620 && c <= 0x064A) || // Arabic letters
      (c >= 0x066E && c <= 0x06D5) ||
      (c >= 0x06E5 && c <= 0x06E6) ||
      (c >= 0x06EE && c <= 0x06EF) ||
      (c >= 0x06FA && c <= 0x06FF) ||
      (c >= 0x0710 && c <= 0x072F) || // Syriac
      (c >= 0x0750 && c <= 0x077F) || // Arabic Supplement
      (c >= 0x0780 && c <= 0x07A5) || // Thaana
      (c >= 0x07CA && c <= 0x07EA) || // N'Ko
      (c >= 0x0800 && c <= 0x0815) || // Samaritan
      (c >= 0x0840 && c <= 0x0858) || // Mandaic
      (c >= 0x0860 && c <= 0x086A) ||
      (c >= 0x08A0 && c <= 0x08C9) || // Arabic Extended-A
      (c >= 0xFB1D && c <= 0xFDFF && c != 0xFB1E) || // presentation forms
      (c >= 0xFE70 && c <= 0xFEFC) ||
      (c >= 0x10800 && c <= 0x10FFF) ||
      (c >= 0x1E800 && c <= 0x1EFFF);

  /// Letters of left-to-right scripts. Punctuation, symbols, emoji and
  /// combining marks fall outside, so they stay neutral.
  static bool _isLtr(int c) =>
      (c >= 0x41 && c <= 0x5A) ||
      (c >= 0x61 && c <= 0x7A) ||
      (c >= 0xC0 && c <= 0x02B8 && c != 0xD7 && c != 0xF7) ||
      (c >= 0x0370 && c <= 0x0373) ||
      (c >= 0x0376 && c <= 0x0482) || // Greek, Cyrillic
      (c >= 0x048A && c <= 0x058F) || // Cyrillic, Armenian
      (c >= 0x0900 && c <= 0x1FFF) || // Indic, South-East Asian, Greek ext.
      (c >= 0x2C00 && c <= 0x2DFF) ||
      (c >= 0x3040 && c <= 0xD7FF) || // Kana, CJK, Hangul
      (c >= 0xF900 && c <= 0xFB1C) ||
      (c >= 0xFF21 && c <= 0xFF3A) ||
      (c >= 0xFF41 && c <= 0xFF5A) ||
      (c >= 0xFF66 && c <= 0xFFDC) ||
      (c >= 0x10000 && c <= 0x107FF) ||
      (c >= 0x11000 && c <= 0x1E7FF) ||
      (c >= 0x20000 && c <= 0x3FFFF);
}
