// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

/// A small multilingual static text embedding, run on the device in pure
/// Dart: [EmbeddingAsset] reads the model from bytes, [MailEmbedder] turns
/// text and emails into vectors, [Int8Vectors], [Int8Head] and
/// [Int8Neighbours] store and compare them as bytes, and [LazyEmbedder]
/// keeps the model in memory only while it is used. See
/// docs/embedding-spike.md and docs/architecture.md.
library;

export 'src/embedding_asset.dart';
export 'src/int8_vectors.dart';
export 'src/lazy_embedder.dart';
export 'src/mail_embedder.dart';
export 'src/tokenizer.dart';
