# tool/embeddings

Builds and evaluates the small on-device text embedding that
`packages/mail_embed` reads. The trial's findings are in
[docs/embedding-spike.md](../../docs/embedding-spike.md); how the app uses
it is in [docs/architecture.md](../../docs/architecture.md).

The app bundles the model: `app/assets/models/mail-embed-54k-256d.bin`
(15 MB), with its manifest (sources, revisions, licence, sha256) and the
MIT notice in `LICENSE.txt` next to it. CI checks the file against the
manifest (`check_asset.sh`). Everything here rebuilds it, byte for byte,
from public, pinned inputs:

| Input | What | Revision | Licence |
| ----- | ---- | -------- | ------- |
| [minishlab/potion-multilingual-128M](https://huggingface.co/minishlab/potion-multilingual-128M) | the base static embedding (500,353 pieces x 256, float32) | `73908c3438cf03b6a01bcb9611d62b23d0726f08` | MIT |
| [allenai/c4](https://huggingface.co/datasets/allenai/c4), `multilingual/` | the first 20,000 documents of shard 0 for en, de, fr, es, ja, zh, ms (plus zh converted to Traditional), to count which pieces are used | `1588ec454efa1a09f29cd18ddd04fe05fc8653a2` | ODC-BY 1.0 |
| `packages/mail_sort/tool/mail_model/` | the made-up training mail, counted too | this repository | MPL 2.0 |

Nobody's real mail is ever an input: not to the vocabulary, not to any
head. Real mail may only be read for evaluation, printing aggregates.

The made-up mail counted is the export of
`packages/mail_sort/tool/export_mail_samples.dart`; the manifest keeps its
sha256 (`made_up_mail_sha256`). The shipped asset counted the export made
at commit `b4d614d` (the trial); later training mail (the multilingual
templates) changes the export, and so the asset, so to rebuild the shipped
file exactly, export from that commit (`git worktree add <dir> b4d614d`,
then run the export there). The 0.6.8 build was redone from scratch (fresh
downloads, empty cache) and gave the same sha256,
`65cffda0be2a445a8e5859c3a8aee14d84316ea1cf50355ac68c15c17757a6a5`.

## Files

- `check_asset.sh`: the bundled file's size and sha256 against its
  manifest (a CI step).

- `build_asset.py`: downloads, prunes the vocabulary to the ~54,000 most
  used pieces (each language weighted equally, every single character seen
  kept), quantises each row to int8 with a float32 scale and writes the
  asset, a manifest (sources, revisions, licence, sha256, coverage) and
  the pruned `tokenizer.json` (the reference tokenizer). The format is
  described at the top of the file.
- `reference.py`: the Python reference embedder, and a plain-Python
  tokenizer that uses only what the asset carries (as the Dart port does).
- `golden.py`: golden tokens and vectors for the Dart tests on the real
  model; fails unless the plain tokenizer and Hugging Face's agree.
- `make_fixture.py`: the tiny made-up model of
  `packages/mail_embed/test/fixtures/` and its golden file.
- `eval_heads.py`: trains softmax heads (embedding alone, embedding plus
  today's hashed features) on the made-up training mail and compares them
  with today's `MailModel` on the held-out sets.
- `neighbours.py`: the corrections nearest-neighbour simulation and the
  service-separation check (aggregates only).

## Running

```sh
python3 -m venv .venv && .venv/bin/pip install -r tool/embeddings/requirements.txt
OUT=/tmp/embed   # anywhere outside the repository

# The made-up mail, with today's model's predictions and features.
(cd packages/mail_sort && dart run tool/export_mail_samples.dart $OUT/mail.jsonl)

# The asset (about 5 minutes the first time: 0.5 GB model, 0.4 GB of text).
.venv/bin/python -I tool/embeddings/build_asset.py --out $OUT --mail $OUT/mail.jsonl

# Dart against Python.
.venv/bin/python -I tool/embeddings/golden.py --asset $OUT/mail-embed-54k-256d \
    --mail $OUT/mail.jsonl --out $OUT/golden.json
(cd packages/mail_embed && MAIL_EMBED_ASSET=$OUT/mail-embed-54k-256d.bin \
    MAIL_EMBED_GOLDEN=$OUT/golden.json dart test test/real_asset_test.dart)

# Quality, neighbours, speed.
.venv/bin/python -I tool/embeddings/eval_heads.py --mail $OUT/mail.jsonl \
    --asset $OUT/mail-embed-54k-256d --n-body 32,64,128,256
.venv/bin/python -I tool/embeddings/neighbours.py --asset $OUT/mail-embed-54k-256d \
    --mail $OUT/mail.jsonl --held-out
(cd packages/mail_embed && dart compile exe tool/bench.dart -o $OUT/bench) && \
    $OUT/bench $OUT/mail-embed-54k-256d.bin $OUT/mail.jsonl
```

`--dim 128` builds the PCA variant (about 100,000 pieces x 128); it was
worse on the evaluation (docs/embedding-spike.md).
