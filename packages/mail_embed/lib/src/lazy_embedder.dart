// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:typed_data';

import 'embedding_asset.dart';
import 'int8_vectors.dart';
import 'mail_embedder.dart';

/// Gives the model's bytes, in the isolate that embeds: read from a file
/// there, or received there from the platform, never sent from another
/// isolate (15 MB copied per task). Must be a top-level or static
/// function, or a closure over plain values, so it can be sent to that
/// isolate.
typedef EmbeddingBytes = Future<Uint8List> Function();

/// What a stored vector was made with: the model's name and what
/// [MailEmbedder.embedMail] reads ([MailEmbedder.textVersion]). A vector
/// with another tag is made again, lazily.
String embeddingTag(EmbeddingAsset asset) =>
    '${asset.name}/${MailEmbedder.textVersion}';

/// The model, loaded on first use and dropped when unused for [keepFor]:
/// 15 MB on the heap only while there is mail to embed. One per isolate;
/// the model itself is never shared between isolates.
final class LazyEmbedder {
  LazyEmbedder(
    this._load, {
    this.keepFor = const Duration(minutes: 3),
    this.retryAfter = const Duration(minutes: 10),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final EmbeddingBytes _load;
  final DateTime Function() _clock;

  /// How long the model stays loaded after its last use.
  final Duration keepFor;

  /// After a failed load, how long before trying again.
  final Duration retryAfter;

  MailEmbedder? _embedder;
  Future<MailEmbedder?>? _loading;
  Timer? _drop;
  DateTime? _failedAt;

  /// How many times the model was loaded (for tests and the benchmark).
  int get loads => _loads;
  int _loads = 0;

  /// How long the last load took.
  Duration? get lastLoad => _lastLoad;
  Duration? _lastLoad;

  /// Whether the model is in memory now.
  bool get isLoaded => _embedder != null;

  /// The tag of the model when loaded (else null).
  String? get tag => _tag;
  String? _tag;

  /// The embedder, loading the model if it is not in memory; null when it
  /// can't be loaded (not bundled, unreadable), then tried again after
  /// [retryAfter]. Each call keeps it loaded [keepFor] longer.
  Future<MailEmbedder?> acquire() async {
    if (_embedder case final e?) {
      _touch();
      return e;
    }
    if (_failedAt case final at? when _clock().difference(at) < retryAfter) {
      return null;
    }
    final e = await (_loading ??= _loadNow());
    if (e != null) _touch();
    return e;
  }

  Future<MailEmbedder?> _loadNow() async {
    final watch = Stopwatch()..start();
    try {
      final asset = EmbeddingAsset.fromBytes(await _load());
      final embedder = MailEmbedder(asset);
      _loads++;
      _lastLoad = watch.elapsed;
      _failedAt = null;
      _tag = embeddingTag(asset);
      return _embedder = embedder;
    } on Object {
      _failedAt = _clock();
      return null;
    } finally {
      _loading = null;
    }
  }

  void _touch() {
    _drop?.cancel();
    _drop = Timer(keepFor, drop);
  }

  /// Lets go of the model now (it is loaded again when next needed).
  void drop() {
    _drop?.cancel();
    _drop = null;
    _embedder = null;
    _tag = null;
  }
}

/// One email's vector, as stored: [Int8Vectors.quantize] of
/// [MailEmbedder.embedMail]. 256 bytes.
extension StoredVectors on MailEmbedder {
  Int8List embedStored({
    String? senderName,
    required String subject,
    required String body,
  }) => Int8Vectors.quantize(
    embedMail(senderName: senderName, subject: subject, body: body),
  );

  /// The vector of the sender's name and the subject alone (what tells
  /// one company's services apart).
  Int8List embedHead({String? senderName, required String subject}) =>
      Int8Vectors.quantize(
        embedMail(senderName: senderName, subject: subject, body: ''),
      );
}
