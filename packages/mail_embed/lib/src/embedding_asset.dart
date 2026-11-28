// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:convert';
import 'dart:typed_data';

/// A static embedding model as tool/embeddings/build_asset.py writes it
/// (format version 1): the tokenizer's pieces and their scores, the
/// normaliser's table, and one int8 row per piece with a float scale.
///
/// Read straight from the bytes: the scores, scales and matrix are views
/// into them, not copies, so a model of 15 MB costs about 15 MB (plus
/// under 1 MB of lookup tables, built on first use).
final class EmbeddingAsset {
  EmbeddingAsset._(
    this._bytes,
    this._normaliserAt, {
    required this.name,
    required this.dim,
    required this.unkId,
    required this.header,
    required this.pieceCount,
    required this.pieceOffsets,
    required this.pieceBytes,
    required this.scores,
    required this.scales,
    required this.matrix,
  });

  static const _magic = [0x43, 0x4d, 0x45, 0x4d]; // CMEM
  static const formatVersion = 1;

  final String name;

  /// The length of each vector.
  final int dim;

  /// The piece that stands for anything not in the vocabulary; it is
  /// left out of every embedding.
  final int unkId;

  /// Everything the build wrote about the model.
  final Map<String, Object?> header;

  /// How many pieces the vocabulary has.
  final int pieceCount;

  /// Where each piece's UTF-8 bytes start in [pieceBytes]; one more than
  /// [pieceCount], the last is the end.
  final Uint32List pieceOffsets;
  final Uint8List pieceBytes;

  /// Each piece's Unigram log probability.
  final Float32List scores;

  /// Row r of the matrix is `matrix[r * dim + i] * scales[r]`.
  final Float32List scales;
  final Int8List matrix;

  final Uint8List _bytes;
  final int _normaliserAt;

  /// The size of the model, in bytes.
  int get lengthInBytes => _bytes.lengthInBytes;

  /// Reads a model from [bytes] (kept, not copied, when they are 4-byte
  /// aligned). Throws a [FormatException] if they are not one.
  factory EmbeddingAsset.fromBytes(Uint8List bytes) {
    if (bytes.offsetInBytes % 4 != 0) bytes = Uint8List.fromList(bytes);
    final data = ByteData.sublistView(bytes);
    if (bytes.length < 12) throw const FormatException('Not an embedding');
    for (var i = 0; i < 4; i++) {
      if (bytes[i] != _magic[i]) {
        throw const FormatException('Not an embedding');
      }
    }
    final version = data.getUint32(4, Endian.little);
    if (version != formatVersion) {
      throw FormatException('Embedding format $version is not supported');
    }
    var at = 8;
    int u32() {
      final v = data.getUint32(at, Endian.little);
      at += 4;
      return v;
    }

    void align() => at += (4 - at % 4) % 4;

    final headerLength = u32();
    final header = jsonDecode(
      utf8.decode(bytes.sublist(at, at + headerLength)),
    ) as Map<String, Object?>;
    at += headerLength;
    align();
    final normaliserAt = at;
    final entries = u32();
    for (var i = 0; i < entries; i++) {
      at += 1 + bytes[at];
      at += 1 + bytes[at];
    }
    align();
    final count = u32();
    final offsets = Uint32List.view(
      bytes.buffer,
      bytes.offsetInBytes + at,
      count + 1,
    );
    at += 4 * (count + 1);
    final pieceBytes = Uint8List.sublistView(bytes, at, at + offsets[count]);
    at += offsets[count];
    align();
    final scores = Float32List.view(
      bytes.buffer,
      bytes.offsetInBytes + at,
      count,
    );
    at += 4 * count;
    final scales = Float32List.view(
      bytes.buffer,
      bytes.offsetInBytes + at,
      count,
    );
    at += 4 * count;
    final dim = header['dim']! as int;
    final matrix = Int8List.view(
      bytes.buffer,
      bytes.offsetInBytes + at,
      count * dim,
    );
    at += count * dim;
    if (at != bytes.length) {
      throw const FormatException('Embedding has the wrong size');
    }
    return EmbeddingAsset._(
      bytes,
      normaliserAt,
      name: header['name'] as String? ?? '',
      dim: dim,
      unkId: header['unk_id']! as int,
      header: header,
      pieceCount: count,
      pieceOffsets: offsets,
      pieceBytes: pieceBytes,
      scores: scores,
      scales: scales,
      matrix: matrix,
    );
  }

  /// The normaliser's table: each key (a character, or a short grapheme)
  /// and what it becomes. Decoded each time it is asked for; the
  /// tokenizer asks once.
  ({Map<int, String> single, Map<String, String> multi}) normaliser() {
    final data = ByteData.sublistView(_bytes);
    var at = _normaliserAt;
    final entries = data.getUint32(at, Endian.little);
    at += 4;
    final single = <int, String>{};
    final multi = <String, String>{};
    for (var i = 0; i < entries; i++) {
      final kl = _bytes[at];
      final key = _utf8(at + 1, kl);
      at += 1 + kl;
      final vl = _bytes[at];
      final value = _utf8(at + 1, vl);
      at += 1 + vl;
      final runes = key.runes;
      if (runes.length == 1) {
        single[runes.first] = value;
      } else {
        multi[key] = value;
      }
    }
    return (single: single, multi: multi);
  }

  /// [length] bytes of UTF-8 at [at], as a string; unlike `utf8.decode`,
  /// a byte order mark at the start is kept (it is a key of its own).
  String _utf8(int at, int length) {
    final b = _bytes;
    final out = <int>[];
    final end = at + length;
    var i = at;
    while (i < end) {
      final c = b[i];
      final l = c < 0x80
          ? 1
          : c < 0xe0
          ? 2
          : c < 0xf0
          ? 3
          : 4;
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
    return String.fromCharCodes(out);
  }
}
