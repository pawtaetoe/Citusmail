# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.
#
# Builds the on-device mail embedding asset (see README.md here):
#
#   python3 -m venv .venv && .venv/bin/pip install -r tool/embeddings/requirements.txt
#   .venv/bin/python -I tool/embeddings/build_asset.py --out <dir> [--dim 256] [--budget-mb 15]
#
# 1. Downloads the base model at a pinned revision (MIT licence).
# 2. Streams a pinned public multilingual text sample (the first documents
#    of one mC4 shard per language, ODC-BY), and the made-up training mail
#    exported by packages/mail_sort/tool/export_mail_samples.dart if given,
#    and counts how often each vocabulary piece is used.
# 3. Keeps every single-character piece seen in the sample (so no script
#    falls back to "unknown"), then the most used pieces, each language
#    weighted equally, until the size budget is met.
# 4. Optionally projects the 256 dimensions down (uncentred PCA), then
#    quantises each row to int8 with its own float32 scale.
# 5. Writes the asset (format below), a JSON manifest (licence, sources,
#    revisions, sha256) and the pruned tokenizer.json used as the Python
#    reference.
#
# Never feed it anyone's real mail: the asset must be reproducible from
# public data and the made-up mail in this repository only.
#
# Asset format, version 1, little-endian, every section 4-byte aligned:
#   "CMEM" u32 version
#   u32 n, n bytes of UTF-8 JSON header (dim, vocab, unk id, ...), pad
#   normaliser: u32 count, then count x (u8 len, key, u8 len, value), pad
#   pieces: u32 count, u32 offsets[count + 1], bytes, pad
#   f32 scores[count]   (Unigram log probabilities)
#   f32 scales[count]   (row r of the matrix is int8 row x scales[r])
#   i8  matrix[count * dim]
import argparse
import gzip
import hashlib
import io
import json
import os
import struct
import sys
import time
import unicodedata
import urllib.request
import zlib
from collections import Counter

import numpy as np

MODEL_REPO = "minishlab/potion-multilingual-128M"
MODEL_REVISION = "73908c3438cf03b6a01bcb9611d62b23d0726f08"
MODEL_LICENSE = "MIT"

CORPUS_REPO = "allenai/c4"
CORPUS_REVISION = "1588ec454efa1a09f29cd18ddd04fe05fc8653a2"
CORPUS_LICENSE = "ODC-BY-1.0"
# (language, shard file): the first documents of shard 0 of each.
CORPUS_SHARDS = [
    ("en", "multilingual/c4-en.tfrecord-00000-of-11264.json.gz"),
    ("de", "multilingual/c4-de.tfrecord-00000-of-02048.json.gz"),
    ("fr", "multilingual/c4-fr.tfrecord-00000-of-02048.json.gz"),
    ("es", "multilingual/c4-es.tfrecord-00000-of-02048.json.gz"),
    ("ja", "multilingual/c4-ja.tfrecord-00000-of-01024.json.gz"),
    ("zh", "multilingual/c4-zh.tfrecord-00000-of-01024.json.gz"),
    ("ms", "multilingual/c4-ms.tfrecord-00000-of-00512.json.gz"),
]
FORMAT_VERSION = 1


def hf_url(repo, path, revision, kind="model"):
    base = "https://huggingface.co"
    prefix = "datasets/" if kind == "dataset" else ""
    return f"{base}/{prefix}{repo}/resolve/{revision}/{path}"


def download(url, dest):
    if os.path.exists(dest):
        return dest
    os.makedirs(os.path.dirname(dest), exist_ok=True)
    tmp = dest + ".part"
    with urllib.request.urlopen(url) as r, open(tmp, "wb") as f:
        while True:
            chunk = r.read(1 << 20)
            if not chunk:
                break
            f.write(chunk)
    os.replace(tmp, dest)
    return dest


def stream_docs(url, limit, max_chars):
    """The first [limit] documents of a gzipped JSON-lines file, streamed."""
    d = zlib.decompressobj(16 + zlib.MAX_WBITS)
    buf = b""
    n = 0
    with urllib.request.urlopen(url) as r:
        while n < limit:
            chunk = r.read(1 << 16)
            if not chunk:
                break
            buf += d.decompress(chunk)
            *lines, buf = buf.split(b"\n")
            for line in lines:
                if not line.strip():
                    continue
                yield json.loads(line)["text"][:max_chars]
                n += 1
                if n >= limit:
                    return


def corpus(cache, docs_per_language, max_chars):
    """{language: [text]}: cached in [cache] as plain JSON."""
    path = os.path.join(cache, f"corpus-{docs_per_language}-{max_chars}.json")
    if os.path.exists(path):
        with open(path) as f:
            return json.load(f)
    out = {}
    for lang, shard in CORPUS_SHARDS:
        url = hf_url(CORPUS_REPO, shard, CORPUS_REVISION, kind="dataset")
        out[lang] = list(stream_docs(url, docs_per_language, max_chars))
        print(f"  corpus {lang}: {len(out[lang])} docs", file=sys.stderr)
    # Traditional Chinese: the Simplified sample converted (OpenCC, s2twp),
    # so the characters and words of Taiwan and Hong Kong are counted too.
    import opencc

    conv = opencc.OpenCC("s2twp")
    out["zh-Hant"] = [conv.convert(t) for t in out["zh"]]
    with open(path, "w") as f:
        json.dump(out, f, ensure_ascii=False)
    return out


# ------------------------------------------------------------ normaliser


def decode_charsmap(b64):
    """The precompiled SentencePiece normaliser (a darts double-array trie
    and a blob of NUL-terminated replacements) as {key: replacement}."""
    import base64

    raw = base64.b64decode(b64)
    (trie_size,) = struct.unpack_from("<I", raw, 0)
    units = np.frombuffer(raw, dtype="<u4", count=trie_size // 4, offset=4).astype(np.int64)
    blob = raw[4 + trie_size:]

    def has_leaf(u):
        return (u >> 8) & 1 == 1

    def value(u):
        return u & ((1 << 31) - 1)

    def label(u):
        return u & ((1 << 31) | 0xFF)

    def offset(u):
        return (u >> 10) << ((u & (1 << 9)) >> 6)

    out = {}

    def walk(pos, key):
        for c in range(1, 256):
            p2 = pos ^ c
            if p2 >= len(units):
                continue
            u = units[p2]
            if label(u) != c:
                continue
            nxt = p2 ^ offset(u)
            k = key + bytes([c])
            if has_leaf(u):
                v = value(units[nxt])
                end = blob.index(b"\0", v)
                out[k.decode("utf-8")] = blob[v:end].decode("utf-8")
            walk(nxt, k)

    walk(offset(units[0]), b"")
    return out


def shipped_normaliser(full):
    """The normaliser entries that can ever apply: tokenizers looks up whole
    graphemes only when they are shorter than 6 UTF-8 bytes, and otherwise
    single characters, so longer keys (about 210,000 of them, nearly all
    Korean jamo sequences: 3 MB) are dead and left out. Exactly the same
    results."""
    return {k: v for k, v in full.items() if len(k) == 1 or len(k.encode()) < 6}


# ------------------------------------------------------------ the model


def load_model(cache):
    root = os.path.join(cache, "model")
    for name in ["tokenizer.json", "config.json", "model.safetensors", "README.md"]:
        download(hf_url(MODEL_REPO, name, MODEL_REVISION), os.path.join(root, name))
    from safetensors.numpy import load_file

    emb = load_file(os.path.join(root, "model.safetensors"))["embeddings"]
    with open(os.path.join(root, "tokenizer.json")) as f:
        tok = json.load(f)
    return tok, emb, root


def count_pieces(tok_json, texts_by_lang):
    from tokenizers import Tokenizer

    tk = Tokenizer.from_str(json.dumps(tok_json))
    counts = {}
    for lang, texts in texts_by_lang.items():
        c = Counter()
        for i in range(0, len(texts), 512):
            for e in tk.encode_batch_fast(texts[i:i + 512], add_special_tokens=False):
                c.update(e.ids)
        counts[lang] = c
        print(f"  counted {lang}: {sum(c.values())} pieces, {len(c)} distinct", file=sys.stderr)
    return counts


def select(vocab, counts, budget_bytes, dim, mail_weight):
    """The ids to keep, ascending."""
    n = len(vocab)
    score = np.zeros(n)
    for lang, c in counts.items():
        total = sum(c.values()) or 1
        w = mail_weight if lang == "mail" else 1.0
        for i, k in c.items():
            score[i] += w * k / total
    keep = {0, 1}  # [PAD], [UNK]
    # Every single character seen anywhere, with and without the word mark.
    for i, (piece, _) in enumerate(vocab):
        bare = piece[1:] if piece.startswith("▁") else piece
        if len(bare) <= 1 and score[i] > 0:
            keep.add(i)
    keep.add(next(i for i, (p, _) in enumerate(vocab) if p == "▁"))

    def size(ids):
        b = sum(len(vocab[i][0].encode()) for i in ids)
        return len(ids) * (dim + 12) + b

    order = np.argsort(-score, kind="stable")
    ids = set(keep)
    used = size(ids)
    for i in order:
        if score[i] <= 0:
            break
        i = int(i)
        if i in ids:
            continue
        cost = dim + 12 + len(vocab[i][0].encode())
        if used + cost > budget_bytes:
            break
        ids.add(i)
        used += cost
    return sorted(ids)


def reduce_dims(emb, dim, weights):
    """Uncentred PCA (an SVD of the frequency-weighted rows), so that the
    zero vector stays "nothing" and mean pooling stays linear."""
    if dim >= emb.shape[1]:
        return emb.astype(np.float32), None
    w = np.sqrt(weights / weights.sum())[:, None]
    _, _, vt = np.linalg.svd(emb * w, full_matrices=False)
    proj = vt[:dim].T.astype(np.float32)
    return (emb @ proj).astype(np.float32), proj


def quantise(emb):
    m = np.abs(emb).max(axis=1)
    scales = np.where(m == 0, 1.0, m / 127.0).astype(np.float32)
    q = np.clip(np.rint(emb / scales[:, None]), -127, 127).astype(np.int8)
    return q, scales


def pad4(b):
    return b + b"\0" * (-len(b) % 4)


def write_asset(path, header, normaliser, pieces, scores, scales, q):
    out = io.BytesIO()
    out.write(b"CMEM" + struct.pack("<I", FORMAT_VERSION))
    h = json.dumps(header, sort_keys=True).encode()
    out.write(pad4(struct.pack("<I", len(h)) + h))
    nb = bytearray(struct.pack("<I", len(normaliser)))
    for k, v in sorted(normaliser.items()):
        kb, vb = k.encode(), v.encode()
        assert len(kb) < 256 and len(vb) < 256
        nb += bytes([len(kb)]) + kb + bytes([len(vb)]) + vb
    out.write(pad4(bytes(nb)))
    blobs = [p.encode() for p in pieces]
    offsets = np.zeros(len(blobs) + 1, dtype="<u4")
    offsets[1:] = np.cumsum([len(b) for b in blobs])
    out.write(struct.pack("<I", len(blobs)) + offsets.tobytes())
    out.write(pad4(b"".join(blobs)))
    out.write(np.asarray(scores, dtype="<f4").tobytes())
    out.write(np.asarray(scales, dtype="<f4").tobytes())
    out.write(q.tobytes())
    data = out.getvalue()
    with open(path, "wb") as f:
        f.write(data)
    return data


def pruned_tokenizer(tok_json, pieces, scores):
    """The base tokenizer with only [pieces] (scores as float32, as stored)."""
    t = json.loads(json.dumps(tok_json))
    t["model"]["vocab"] = [[p, float(s)] for p, s in zip(pieces, scores)]
    t["model"]["unk_id"] = pieces.index("[UNK]")
    t["added_tokens"] = [
        dict(a, id=pieces.index(a["content"])) for a in t["added_tokens"] if a["content"] in pieces
    ]
    return t


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", required=True)
    ap.add_argument("--cache", default=None, help="downloads (default: <out>/cache)")
    ap.add_argument("--dim", type=int, default=256)
    ap.add_argument("--budget-mb", type=float, default=15.0, help="MB (10^6 bytes) for the whole asset")
    ap.add_argument("--docs", type=int, default=20000, help="documents per language")
    ap.add_argument("--max-chars", type=int, default=4000)
    ap.add_argument("--mail", default=None, help="made-up training mail (JSON lines)")
    ap.add_argument("--mail-weight", type=float, default=2.0)
    ap.add_argument("--name", default=None)
    args = ap.parse_args()
    cache = args.cache or os.path.join(args.out, "cache")
    os.makedirs(args.out, exist_ok=True)
    t0 = time.time()

    tok, emb, _ = load_model(cache)
    vocab = tok["model"]["vocab"]
    assert len(vocab) == emb.shape[0], (len(vocab), emb.shape)
    texts = corpus(cache, args.docs, args.max_chars)
    mail_sha = None
    if args.mail:
        mail_sha = sha256(args.mail)
        with open(args.mail) as f:
            rows = [json.loads(line) for line in f]
        texts["mail"] = [r["embed_text"] for r in rows if r.get("split") == "train"]
    # Keyed by the made-up mail too: other mail counts other pieces.
    counts_key = f"{args.docs}-{args.max_chars}-{len(texts)}" + (f"-{mail_sha[:12]}" if mail_sha else "")
    counts_path = os.path.join(cache, f"counts-{counts_key}.json")
    if os.path.exists(counts_path):
        with open(counts_path) as f:
            counts = {k: Counter({int(i): n for i, n in v.items()}) for k, v in json.load(f).items()}
    else:
        counts = count_pieces(tok, texts)
        with open(counts_path, "w") as f:
            json.dump({k: dict(v) for k, v in counts.items()}, f)

    norm = tok["normalizer"]["normalizers"][0]["normalizers"][0]
    assert norm["type"] == "Precompiled"
    charsmap = shipped_normaliser(decode_charsmap(norm["precompiled_charsmap"]))
    norm_bytes = sum(len(k.encode()) + len(v.encode()) + 2 for k, v in charsmap.items())
    budget = int(args.budget_mb * 1_000_000) - norm_bytes - 4096
    ids = select(vocab, counts, budget, args.dim, args.mail_weight)
    pieces = [vocab[i][0] for i in ids]
    scores = np.array([vocab[i][1] for i in ids], dtype=np.float32)
    freq = np.array([sum(c.get(i, 0) for c in counts.values()) + 1 for i in ids], dtype=np.float64)
    reduced, proj = reduce_dims(emb[ids], args.dim, freq)
    q, scales = quantise(reduced)

    name = args.name or f"mail-embed-{len(ids) // 1000}k-{args.dim}d"
    header = {
        "name": name,
        "dim": args.dim,
        "vocab": len(ids),
        "unk_id": pieces.index("[UNK]"),
        "tokenizer": "unigram-metaspace-xlmr",
        "normalize": True,
        "normaliser_entries": len(charsmap),
    }
    asset = os.path.join(args.out, name + ".bin")
    data = write_asset(asset, header, charsmap, pieces, scores, scales, q)
    ref = pruned_tokenizer(tok, pieces, scores)
    with open(os.path.join(args.out, name + ".tokenizer.json"), "w") as f:
        json.dump(ref, f, ensure_ascii=False)
    np.save(os.path.join(args.out, name + ".ids.npy"), np.array(ids, dtype=np.int32))
    if proj is not None:
        np.save(os.path.join(args.out, name + ".proj.npy"), proj)

    covered = {}
    for lang, c in counts.items():
        total = sum(c.values())
        kept = set(ids)
        covered[lang] = round(sum(n for i, n in c.items() if i in kept) / total, 4)
    manifest = {
        "name": name,
        "format_version": FORMAT_VERSION,
        "file": os.path.basename(asset),
        "bytes": len(data),
        "sha256": sha256(asset),
        "dim": args.dim,
        "vocab": len(ids),
        "base_model": {
            "repo": MODEL_REPO,
            "revision": MODEL_REVISION,
            "license": MODEL_LICENSE,
            "vocab": len(vocab),
            "dim": int(emb.shape[1]),
            "tokenizer": "Unigram (XLM-RoBERTa SentencePiece via BAAI/bge-m3), Metaspace, Precompiled nmt-nfkc",
        },
        "vocabulary_sample": {
            "repo": CORPUS_REPO,
            "revision": CORPUS_REVISION,
            "license": CORPUS_LICENSE,
            "shards": dict(CORPUS_SHARDS),
            "docs_per_language": args.docs,
            "max_chars": args.max_chars,
            "traditional_chinese": "zh converted with opencc-python-reimplemented s2twp",
            "made_up_mail": bool(args.mail),
            # The export of packages/mail_sort/tool/export_mail_samples.dart
            # that was counted: the same file gives the same asset.
            "made_up_mail_sha256": mail_sha,
            "mail_weight": args.mail_weight,
        },
        "token_coverage": covered,
        "reduction": "uncentred PCA" if proj is not None else None,
        "quantisation": "int8 per row, float32 scale",
        "build_seconds": round(time.time() - t0, 1),
    }
    with open(os.path.join(args.out, name + ".manifest.json"), "w") as f:
        json.dump(manifest, f, indent=2, ensure_ascii=False)
    print(json.dumps(manifest, indent=2, ensure_ascii=False))


if __name__ == "__main__":
    main()
