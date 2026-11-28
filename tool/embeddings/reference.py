# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.
#
# The Python reference for packages/mail_embed: reads an asset written by
# build_asset.py and embeds text the way the Dart embedder must. Two
# tokenizers: the Hugging Face one (the pruned tokenizer.json build_asset.py
# writes, with the model's own normaliser), and a plain-Python one that uses
# only what the asset carries, as the Dart port does. They are compared in
# golden.py.
import json
import struct
import unicodedata

import numpy as np
import regex

# What the Dart embedder reads of an email: the sender's name and the
# subject (up to HEAD_TOKENS pieces), then the start of the body (up to
# max_body_tokens pieces, from at most BODY_CHARS_PER_TOKEN characters a
# piece).
HEAD_CHARS = 400
HEAD_TOKENS = 64
BODY_CHARS_PER_TOKEN = 6
WORD = "▁"


class Asset:
    def __init__(self, path):
        with open(path, "rb") as f:
            d = f.read()
        assert d[:4] == b"CMEM", "not an embedding asset"
        (self.version,) = struct.unpack_from("<I", d, 4)
        o = 8
        (n,) = struct.unpack_from("<I", d, o)
        o += 4
        self.header = json.loads(d[o:o + n])
        o += n
        o += -o % 4
        (c,) = struct.unpack_from("<I", d, o)
        o += 4
        self.normaliser = {}
        for _ in range(c):
            kl = d[o]
            k = d[o + 1:o + 1 + kl].decode()
            o += 1 + kl
            vl = d[o]
            v = d[o + 1:o + 1 + vl].decode()
            o += 1 + vl
            self.normaliser[k] = v
        o += -o % 4
        (p,) = struct.unpack_from("<I", d, o)
        o += 4
        offsets = np.frombuffer(d, dtype="<u4", count=p + 1, offset=o)
        o += 4 * (p + 1)
        blob = d[o:o + int(offsets[-1])]
        self.pieces = [blob[offsets[i]:offsets[i + 1]].decode() for i in range(p)]
        o += int(offsets[-1])
        o += -o % 4
        self.scores = np.frombuffer(d, dtype="<f4", count=p, offset=o)
        o += 4 * p
        self.scales = np.frombuffer(d, dtype="<f4", count=p, offset=o)
        o += 4 * p
        dim = self.header["dim"]
        self.matrix = np.frombuffer(d, dtype=np.int8, count=p * dim, offset=o).reshape(p, dim)
        o += p * dim
        assert o == len(d), (o, len(d))
        self.dim = dim
        self.unk_id = self.header["unk_id"]
        self.rows = self.matrix.astype(np.float32) * self.scales[:, None]


# ------------------------------------------------------------ plain Python

_PUNCT = set('!"#$%&\'()*+,-./:;<=>?@[\\]^_`{|}~')


def _transform(table, chunk):
    """The replacement of the shortest prefix of [chunk] in [table]."""
    for i in range(1, len(chunk) + 1):
        v = table.get(chunk[:i])
        if v is not None:
            return v
    return None


def normalise(table, text):
    out = []
    for g in regex.findall(r"\X", text):
        if len(g.encode()) < 6:
            v = _transform(table, g)
            if v is not None:
                out.append(v)
                continue
        for c in g:
            v = table.get(c)
            out.append(c if v is None else v)
    s = "".join(out)
    spaced = []
    for c in s:
        if c in _PUNCT:
            spaced.append(" " + c + " ")
        elif c.isspace():
            spaced.append(" ")
        else:
            spaced.append(c)
    s = " ".join("".join(spaced).split())
    if not s:
        return ""
    s = s.replace(" ", WORD)
    if not s.startswith(WORD):
        s = WORD + s
    return s


class PlainTokenizer:
    """Unigram Viterbi as Hugging Face tokenizers does it."""

    def __init__(self, asset):
        self.a = asset
        self.ids = {p: i for i, p in enumerate(asset.pieces)}
        self.max_len = max(len(p) for p in asset.pieces)
        self.unk_score = float(np.float64(asset.scores.astype(np.float64).min())) - 10.0

    def encode(self, text):
        s = normalise(self.a.normaliser, text)
        n = len(s)
        best = [(-np.inf, -1, -1)] * (n + 1)  # score, start, id
        best[0] = (0.0, -1, -1)
        for i in range(n):
            here = best[i][0]
            single = False
            for j in range(i + 1, min(n, i + self.max_len) + 1):
                t = self.ids.get(s[i:j])
                if t is None:
                    continue
                cand = here + float(self.a.scores[t])
                if best[j][1] < 0 or cand > best[j][0]:
                    best[j] = (cand, i, t)
                if j == i + 1:
                    single = True
            if not single:
                cand = here + self.unk_score
                if best[i + 1][1] < 0 or cand > best[i + 1][0]:
                    best[i + 1] = (cand, i, self.a.unk_id)
        out = []
        j = n
        while j > 0:
            _, i, t = best[j]
            out.append(t)
            j = i
        out.reverse()
        return out


# ------------------------------------------------------------ embedding


class Reference:
    def __init__(self, asset_path, tokenizer_json=None):
        self.a = Asset(asset_path)
        if tokenizer_json:
            from tokenizers import Tokenizer

            self.hf = Tokenizer.from_file(tokenizer_json)
        else:
            self.hf = None
        self.plain = PlainTokenizer(self.a)

    def ids(self, text, plain=False):
        if plain or self.hf is None:
            raw = self.plain.encode(text)
        else:
            raw = self.hf.encode(text, add_special_tokens=False).ids
        return [i for i in raw if i != self.a.unk_id]

    def pool(self, ids):
        v = np.zeros(self.a.dim, dtype=np.float64)
        for i in ids:
            v += self.a.rows[i]
        n = np.linalg.norm(v)
        return (v / n if n > 0 else v).astype(np.float32)

    def embed(self, text, max_tokens=512, plain=False):
        return self.pool(self.ids(text, plain)[:max_tokens])

    def mail_ids(self, sender, subject, body, max_body_tokens=128, plain=False):
        head = ((sender or "") + "\n" + (subject or ""))[:HEAD_CHARS]
        h = self.ids(head, plain)[:HEAD_TOKENS]
        b = self.ids((body or "")[: max_body_tokens * BODY_CHARS_PER_TOKEN], plain)[:max_body_tokens]
        return h, b

    def embed_mail(self, sender, subject, body, max_body_tokens=128, plain=False):
        h, b = self.mail_ids(sender, subject, body, max_body_tokens, plain)
        return self.pool(h + b)
