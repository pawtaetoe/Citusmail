# mail_embed

A small multilingual static text embedding, run on the device in pure
Dart, in the app's background isolates only. See
[docs/embedding-spike.md](../../docs/embedding-spike.md) for what it is
for, how good it is and what it costs, and
[docs/architecture.md](../../docs/architecture.md) for how the app uses
it.

- `EmbeddingAsset.fromBytes` reads a model written by
  `tool/embeddings/build_asset.py` (format version 1). The scores, scales
  and int8 matrix are views into the bytes, not copies.
- `UnigramTokenizer` is the model's own tokenizer (XLM-RoBERTa's
  SentencePiece Unigram, as Hugging Face tokenizers runs it): the
  precompiled NFKC normaliser over graphemes, punctuation split, white
  space folded, Metaspace, Viterbi. It gives the same pieces as the
  Python reference (tested on 622 strings in seven languages plus edge
  cases: full-width, combining marks, emoji, control characters, lone
  surrogates).
- `MailEmbedder.embed` and `embedMail` pool the pieces' rows (mean, then
  length one). `embedMail` reads the sender's name and subject (at most
  64 pieces) and the start of the body (at most 128 pieces by default).
- `Int8Vectors`, `Int8Head`, `Int8Neighbours`: the 256-byte form kept
  per email, a softmax head over it and a brute-force nearest-neighbour
  search, with integer sums.

- `LazyEmbedder`: the model loaded on first use in the isolate that
  embeds (from bytes read there), and dropped after a few idle minutes.

The app bundles the model (`app/assets/models/`). The tests use a tiny made-up one
(`test/fixtures/tiny.bin`, 5.6 KB, with golden tokens and vectors from the
Python reference); `test/real_asset_test.dart` checks the bundled one (against the Python
reference's golden file when given). `tool/bench.dart` measures speed and memory.

No network, no files, no FFI: it only reads the bytes it is given.
Depends on `characters` (grapheme clusters; already shipped with Flutter).
