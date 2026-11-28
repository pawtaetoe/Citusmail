# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.
#
# Writes the tiny made-up model packages/mail_embed's tests use, and its
# golden tokens and vectors (from the plain-Python reference):
#
#   .venv/bin/python -I tool/embeddings/make_fixture.py --tokenizer <base tokenizer.json>
#
# The vocabulary, scores and vectors are invented (a seeded random
# generator; 8 dimensions); only a few dozen normaliser entries come from
# the base model's table, and each test string is checked to normalise
# the same with them as with the whole table.
import argparse
import json
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import build_asset  # noqa: E402
from reference import Reference, normalise  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "..", "..", "packages", "mail_embed", "test", "fixtures")
W = "▁"

WORDS = [
    "your", "booking", "book", "is", "confirmed", "confirm", "flight", "train",
    "ticket", "tickets", "hotel", "parcel", "shipped", "receipt", "sale", "off",
    "save", "now", "the", "to", "from", "for", "on", "at", "hello", "world",
    "café", "fi", "nance", "Ihre", "Buchung", "Reservierung", "votre", "réservation",
    "tempahan", "anda", "reserva", "su", "de", "la",
]
SUBWORDS = ["ing", "ed", "s", "er", "ation", "un", "re", "tion", "ung"]
CJK = ["予", "約", "確", "認", "航", "班", "已", "发", "货", "您", "的", "訂", "單", "出", "貨", "ご", "あ", "り", "が", "と", "う"]
CJK_WORDS = ["予約", "航班", "发货", "訂單", "ありがとう"]
NORMALISER_KEYS = (
    [chr(c) for c in range(0xFF01, 0xFF5F)]  # full-width ASCII
    + ["\u3000", "\u00a0", "\u2003", "ﬁ", "①", "②", "③", "½", "™", "\u200b"]
    + ["e\u0301", "a\u0300", "é", "\x00", "\x07", "\x7f", "\ufeff", "\ufffd"]
)
TESTS = [
    "Your booking is confirmed",
    "your BOOKING is confirmed!!",
    "Ｙｏｕｒ\u3000ｂｏｏｋｉｎｇ\u3000ｉｓ\u3000ｃｏｎｆｉｒｍｅｄ！",
    "ﬁnance at the café",
    "cafe\u0301 and café are the same",
    "Save 30% off now: flights from $49",
    "  spaced\t\tout \n\n text  ",
    "",
    "   ",
    "您的予約已确认 航班 已发货",
    "訂單出貨 ありがとうございます",
    "Ihre Buchung / votre réservation / su reserva / tempahan anda",
    "unknown ŵ ŷ letters ζ",
    "emoji 😀 and ① ② ③",
    "zero\u200bwidth and bom\ufeff",
    "▁already marked",
    "a\x00b\x07c\x7fd",
    "\ud83d lone",
    "re-booking re:booking (booking) [booking]",
]
MAILS = [
    ("Example Rail", "Your train tickets", "Your booking is confirmed. Hello world " * 20),
    (None, "Save now", "Sale: 50% off flights from the hotel to the train " * 30),
    ("航班", "予約確認", "您的航班已确认。ありがとう" * 10),
]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--tokenizer", required=True, help="the base model's tokenizer.json")
    args = ap.parse_args()
    with open(args.tokenizer) as f:
        base = json.load(f)
    full = build_asset.decode_charsmap(base["normalizer"]["normalizers"][0]["normalizers"][0]["precompiled_charsmap"])
    table = {k: full[k] for k in NORMALISER_KEYS if k in full}
    for t in TESTS:
        safe = t.encode("utf-16", "surrogatepass").decode("utf-16", "replace")
        assert normalise(table, safe) == normalise(full, safe), t

    pieces = ["[PAD]", "[UNK]", W, ",", ".", "!", "?", ":", "%", "$", "/", "-", "(", ")", "[", "]"]
    pieces += [c for c in "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789éè"]
    pieces += [W + c for c in "abcdefghijklmnopqrstuvwxyz0123456789"]
    pieces += [W + w for w in WORDS] + SUBWORDS + CJK + [W + c for c in CJK[:6]] + CJK_WORDS + [W + w for w in CJK_WORDS]
    seen = set()
    pieces = [p for p in pieces if not (p in seen or seen.add(p))]
    rng = np.random.default_rng(20261128)
    # Longer pieces are likelier, as in a trained Unigram model.
    scores = np.array([-13.5 if p.startswith("[") and len(p) > 2 else -8.0 + 0.6 * len(p) + rng.uniform(-0.5, 0.5) for p in pieces], dtype=np.float32)
    dim = 8
    emb = rng.normal(size=(len(pieces), dim)).astype(np.float32) * rng.uniform(0.2, 1.5, size=(len(pieces), 1)).astype(np.float32)
    emb[0] = 0
    q, scales = build_asset.quantise(emb)
    header = {"name": "tiny-fixture", "dim": dim, "vocab": len(pieces), "unk_id": 1, "tokenizer": "unigram-metaspace-xlmr", "normalize": True, "normaliser_entries": len(table)}
    os.makedirs(OUT, exist_ok=True)
    path = os.path.join(OUT, "tiny.bin")
    build_asset.write_asset(path, header, table, pieces, scores, scales, q)

    r = Reference(path)
    texts = []
    for t in TESTS:
        safe = t.encode("utf-16", "surrogatepass").decode("utf-16", "replace")
        ids = r.ids(safe)
        texts.append({"text": t, "normalised": normalise(table, safe), "ids": ids, "pieces": [pieces[i] for i in ids], "vector": [round(float(v), 7) for v in r.pool(ids)]})
    mails = []
    for sender, subject, body in MAILS:
        for n in (4, 16, 128):
            v = r.embed_mail(sender, subject, body, n)
            mails.append({"sender_name": sender, "subject": subject, "body": body, "body_tokens": n, "vector": [round(float(x), 7) for x in v]})
    with open(os.path.join(OUT, "tiny_golden.json"), "w") as f:
        json.dump({"asset_sha256": build_asset.sha256(path), "texts": texts, "mails": mails}, f, indent=1)
    print(f"wrote {path}: {os.path.getsize(path)} bytes, {len(pieces)} pieces, {len(table)} normaliser entries")


if __name__ == "__main__":
    main()
