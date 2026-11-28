// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:typed_data';

import 'package:characters/characters.dart';

import 'embedding_asset.dart';

/// The model's own tokenizer, as Hugging Face tokenizers runs it for
/// XLM-RoBERTa style models (BAAI/bge-m3's, which the model is distilled
/// from):
///
/// 1. The SentencePiece "precompiled" normaliser (NFKC and a few more):
///    each grapheme shorter than 6 UTF-8 bytes is looked up whole (the
///    shortest key that starts it wins), else each character alone.
/// 2. ASCII punctuation gets a space on each side, runs of white space
///    become one, the ends are trimmed.
/// 3. Metaspace: spaces become `▁`, and `▁` goes in front.
/// 4. Unigram: the Viterbi path of highest total log probability over
///    the pieces; a character no piece starts with is unknown (scored
///    the lowest piece's score minus 10).
///
/// Unknown pieces are left out of what [encode] returns. Works on UTF-8
/// bytes in reused buffers: no objects per character or piece.
final class UnigramTokenizer {
  UnigramTokenizer(this.asset) {
    var min = double.infinity;
    for (final s in asset.scores) {
      if (s < min) min = s;
    }
    _unkScore = min - 10;
    _buildTable();
  }

  final EmbeddingAsset asset;
  late final double _unkScore;

  late final ({Map<int, String> single, Map<String, String> multi})
  _normaliser = asset.normaliser();

  // The pieces and every prefix of them (at character boundaries), by
  // hash: the piece, and how many of its bytes the key is.
  late Int32List _slotPiece;
  late Uint8List _slotLength;
  late int _mask;

  // Reused buffers.
  Uint8List _text = Uint8List(1024);
  int _textLength = 0;
  bool _pending = false;
  Float64List _best = Float64List(1025);
  Int32List _from = Int32List(1025);
  Int32List _id = Int32List(1025);
  Int32List _out = Int32List(256);

  static const _fnvStart = 0x811c9dc5;
  static const _fnvPrime = 0x01000193;

  /// The size of the lookup tables, in bytes.
  int get tableBytes => _slotPiece.lengthInBytes + _slotLength.lengthInBytes;

  void _buildTable() {
    final n = asset.pieceCount;
    var size = 1;
    while (size < n * 3) {
      size <<= 1;
    }
    _slotPiece = Int32List(size)..fillRange(0, size, -1);
    _slotLength = Uint8List(size);
    _mask = size - 1;
    var used = 0;
    final offsets = asset.pieceOffsets;
    final bytes = asset.pieceBytes;
    for (var p = 0; p < n; p++) {
      final start = offsets[p];
      final end = offsets[p + 1];
      if (end - start > 255) continue;
      var h = _fnvStart;
      var i = start;
      while (i < end) {
        final next = i + _charLength(bytes[i]);
        for (; i < next && i < end; i++) {
          h = ((h ^ bytes[i]) * _fnvPrime) & 0xffffffff;
        }
        final length = i - start;
        var slot = h & _mask;
        while (true) {
          final q = _slotPiece[slot];
          if (q < 0) {
            _slotPiece[slot] = p;
            _slotLength[slot] = length;
            used++;
            break;
          }
          if (_slotLength[slot] == length &&
              _same(bytes, offsets[q], bytes, start, length)) {
            // The whole piece takes the place of a mere prefix.
            if (i == end) _slotPiece[slot] = p;
            break;
          }
          slot = (slot + 1) & _mask;
        }
      }
    }
    if (used * 10 > size * 7) {
      throw StateError('Tokenizer table too full');
    }
  }

  static bool _same(Uint8List a, int at, Uint8List b, int bt, int length) {
    for (var k = 0; k < length; k++) {
      if (a[at + k] != b[bt + k]) return false;
    }
    return true;
  }

  static int _charLength(int lead) => lead < 0x80
      ? 1
      : lead < 0xe0
      ? 2
      : lead < 0xf0
      ? 3
      : 4;

  /// The ids of [text]'s pieces (unknown ones left out), at most
  /// [maxTokens], in a list that is reused by the next call.
  Int32List encode(String text, {int maxTokens = 1 << 30}) {
    _normalise(text);
    final count = _viterbi(maxTokens);
    return Int32List.sublistView(_out, 0, count);
  }

  /// [text] as the model sees it after normalising (for tests).
  String normalised(String text) {
    _normalise(text);
    return String.fromCharCodes(_decodeUtf8(_text, _textLength));
  }

  static List<int> _decodeUtf8(Uint8List b, int n) {
    final out = <int>[];
    var i = 0;
    while (i < n) {
      final c = b[i];
      final l = _charLength(c);
      var cp = l == 1
          ? c
          : l == 2
          ? c & 0x1f
          : l == 3
          ? c & 0x0f
          : c & 0x07;
      for (var k = 1; k < l; k++) {
        cp = (cp << 6) | (b[i + k] & 0x3f);
      }
      out.add(cp);
      i += l;
    }
    return out;
  }

  // ------------------------------------------------------------ normaliser

  void _normalise(String text) {
    _textLength = 0;
    _pending = false;
    final n = text.length;
    var i = 0;
    CharacterRange? range;
    var rangeEnd = -1;
    while (i < n) {
      final c = text.codeUnitAt(i);
      // Fast path: an ASCII character followed by one is its own
      // grapheme (but CR LF is one).
      if (c < 0x80 &&
          (i + 1 == n || text.codeUnitAt(i + 1) < 0x80) &&
          !(c == 0x0d && i + 1 < n && text.codeUnitAt(i + 1) == 0x0a)) {
        _single(c);
        i++;
        continue;
      }
      // Otherwise the grapheme that starts here, from one range that
      // moves along while the text is not plain ASCII.
      if (range == null || rangeEnd != i) {
        range = CharacterRange.at(text, i);
      }
      range.moveNext();
      final end = n - range.stringAfterLength;
      _grapheme(text, i, end);
      i = rangeEnd = end;
    }
  }

  void _grapheme(String text, int start, int end) {
    // Code points, and their UTF-8 length.
    var utf8Length = 0;
    var cps = 0;
    for (var k = start; k < end; k++) {
      final cp = _codePointAt(text, k);
      if (cp > 0xffff) k++;
      utf8Length += cp < 0x80
          ? 1
          : cp < 0x800
          ? 2
          : cp < 0x10000
          ? 3
          : 4;
      cps++;
    }
    if (utf8Length < 6) {
      // The shortest key that starts the grapheme.
      final first = _codePointAt(text, start);
      final firstEnd = start + (first > 0xffff ? 2 : 1);
      final one = _normaliser.single[first];
      if (one != null) {
        _emitString(one);
        return;
      }
      if (cps > 1) {
        var k = firstEnd;
        while (k < end) {
          final cp = _codePointAt(text, k);
          k += cp > 0xffff ? 2 : 1;
          final v = _normaliser.multi[text.substring(start, k)];
          if (v != null) {
            _emitString(v);
            return;
          }
        }
      }
    }
    for (var k = start; k < end; k++) {
      final cp = _codePointAt(text, k);
      if (cp > 0xffff) k++;
      _single(cp);
    }
  }

  static int _codePointAt(String s, int i) {
    final c = s.codeUnitAt(i);
    if (c >= 0xd800 && c < 0xdc00 && i + 1 < s.length) {
      final d = s.codeUnitAt(i + 1);
      if (d >= 0xdc00 && d < 0xe000) {
        return 0x10000 + ((c - 0xd800) << 10) + (d - 0xdc00);
      }
    }
    // A lone surrogate is not text.
    if (c >= 0xd800 && c < 0xe000) return 0xfffd;
    return c;
  }

  void _single(int cp) {
    final v = _normaliser.single[cp];
    if (v == null) {
      _char(cp);
    } else {
      _emitString(v);
    }
  }

  void _emitString(String s) {
    for (var k = 0; k < s.length; k++) {
      final cp = _codePointAt(s, k);
      if (cp > 0xffff) k++;
      _char(cp);
    }
  }

  static final _punct = () {
    final t = Uint8List(128);
    for (final c in r'''!"#$%&'()*+,-./:;<=>?@[\]^_`{|}~'''.codeUnits) {
      t[c] = 1;
    }
    return t;
  }();

  /// Unicode White_Space.
  static bool _white(int c) =>
      (c >= 0x09 && c <= 0x0d) ||
      c == 0x20 ||
      c == 0x85 ||
      c == 0xa0 ||
      c == 0x1680 ||
      (c >= 0x2000 && c <= 0x200a) ||
      c == 0x2028 ||
      c == 0x2029 ||
      c == 0x202f ||
      c == 0x205f ||
      c == 0x3000;

  void _char(int cp) {
    if (cp < 0x80 && _punct[cp] == 1) {
      _space();
      _put(cp);
      _space();
    } else if (_white(cp)) {
      _space();
    } else {
      _put(cp);
    }
  }

  void _space() {
    if (_textLength > 0) _pending = true;
  }

  void _put(int cp) {
    if (_textLength == 0 ? cp != 0x2581 : _pending) _putUtf8(0x2581);
    _pending = false;
    _putUtf8(cp);
  }

  void _putUtf8(int cp) {
    if (_textLength + 4 > _text.length) {
      _text = Uint8List(_text.length * 2)..setRange(0, _textLength, _text);
    }
    final t = _text;
    if (cp < 0x80) {
      t[_textLength++] = cp;
    } else if (cp < 0x800) {
      t[_textLength++] = 0xc0 | (cp >> 6);
      t[_textLength++] = 0x80 | (cp & 0x3f);
    } else if (cp < 0x10000) {
      t[_textLength++] = 0xe0 | (cp >> 12);
      t[_textLength++] = 0x80 | ((cp >> 6) & 0x3f);
      t[_textLength++] = 0x80 | (cp & 0x3f);
    } else {
      t[_textLength++] = 0xf0 | (cp >> 18);
      t[_textLength++] = 0x80 | ((cp >> 12) & 0x3f);
      t[_textLength++] = 0x80 | ((cp >> 6) & 0x3f);
      t[_textLength++] = 0x80 | (cp & 0x3f);
    }
  }

  // ------------------------------------------------------------ Viterbi

  int _viterbi(int maxTokens) {
    final n = _textLength;
    if (_best.length < n + 1) {
      _best = Float64List(n + 1);
      _from = Int32List(n + 1);
      _id = Int32List(n + 1);
    }
    final best = _best;
    final from = _from;
    final ids = _id;
    for (var j = 0; j <= n; j++) {
      from[j] = -1;
    }
    best[0] = 0;
    final text = _text;
    final scores = asset.scores;
    final offsets = asset.pieceOffsets;
    final pieces = asset.pieceBytes;
    final unk = asset.unkId;
    var i = 0;
    while (i < n) {
      final here = best[i];
      final first = _charLength(text[i]);
      var single = false;
      var h = _fnvStart;
      var j = i;
      while (j < n) {
        final next = j + _charLength(text[j]);
        for (; j < next; j++) {
          h = ((h ^ text[j]) * _fnvPrime) & 0xffffffff;
        }
        final length = j - i;
        if (length > 255) break;
        var slot = h & _mask;
        var piece = -1;
        while (true) {
          final q = _slotPiece[slot];
          if (q < 0) break;
          if (_slotLength[slot] == length &&
              _same(pieces, offsets[q], text, i, length)) {
            piece = q;
            break;
          }
          slot = (slot + 1) & _mask;
        }
        if (piece < 0) break; // no piece starts like this
        if (offsets[piece + 1] - offsets[piece] != length) continue;
        final candidate = here + scores[piece];
        if (from[j] < 0 || candidate > best[j]) {
          best[j] = candidate;
          from[j] = i;
          ids[j] = piece;
        }
        if (length == first) single = true;
      }
      if (!single) {
        final j = i + first;
        final candidate = here + _unkScore;
        if (from[j] < 0 || candidate > best[j]) {
          best[j] = candidate;
          from[j] = i;
          ids[j] = unk;
        }
      }
      i += first;
    }
    // Back from the end, then reversed; unknown pieces left out.
    var count = 0;
    var j = n;
    while (j > 0) {
      final id = ids[j];
      if (id != unk) {
        if (count == _out.length) {
          _out = Int32List(_out.length * 2)..setRange(0, count, _out);
        }
        _out[count++] = id;
      }
      j = from[j];
    }
    for (var a = 0, b = count - 1; a < b; a++, b--) {
      final t = _out[a];
      _out[a] = _out[b];
      _out[b] = t;
    }
    return count < maxTokens ? count : maxTokens;
  }
}
