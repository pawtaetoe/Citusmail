# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.
#
# Evaluates small heads over the mail embeddings against today's MailModel,
# on the made-up mail only:
#
#   (cd packages/mail_sort && dart run tool/export_mail_samples.dart /tmp/x/mail.jsonl)
#   .venv/bin/python -I tool/embeddings/eval_heads.py --mail /tmp/x/mail.jsonl \
#       --asset /tmp/x/out/mail-embed-53k-256d [--asset ...] [--full <base model dir>]
#
# Trains on the synthetic training mail (split "train"), tests on the
# held-out mail (split "eval": fixtures, classifier evaluation, held-out
# set, multilingual held-out set). Prints tables; with --save, keeps the
# heads and embeddings for real_mail.py and knn.py.
import argparse
import json
import os
import pickle
import sys
import time

import numpy as np
from scipy import sparse
from sklearn.linear_model import LogisticRegression

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from reference import BODY_CHARS_PER_TOKEN, HEAD_CHARS, HEAD_TOKENS, Reference  # noqa: E402

CLASSES = [
    "none", "marketing", "subscription", "delivery", "flight", "train",
    "stay", "event", "restaurant", "car", "account", "appointment",
]
BOOKING = {"flight", "train", "stay", "event", "restaurant", "car"}
KINDS = ["none", "subscription", "delivery", "booking", "account", "appointment"]
BUCKETS = 1 << 14


def kind_of(c):
    if c in ("none", "marketing"):
        return "none"
    if c in BOOKING or c == "booking":
        return "booking"
    return c


def class_probs_to_kinds(p):
    out = np.zeros((p.shape[0], len(KINDS)))
    for ci, c in enumerate(CLASSES):
        out[:, KINDS.index(kind_of(c))] += p[:, ci]
    return out


def features(rows):
    data, ind, ptr = [], [], [0]
    for r in rows:
        ind.extend(r["buckets"])
        data.extend(r["values"])
        ptr.append(len(ind))
    return sparse.csr_matrix((data, ind, ptr), shape=(len(rows), BUCKETS))


class FullModel:
    """The unpruned float32 base model, as an upper bound."""

    def __init__(self, root):
        from safetensors.numpy import load_file
        from tokenizers import Tokenizer

        self.emb = load_file(os.path.join(root, "model.safetensors"))["embeddings"]
        self.hf = Tokenizer.from_file(os.path.join(root, "tokenizer.json"))
        self.dim = self.emb.shape[1]

    def ids(self, text):
        return [i for i in self.hf.encode(text, add_special_tokens=False).ids if i != 1]

    def pool(self, ids):
        v = self.emb[ids].astype(np.float64).sum(0) if ids else np.zeros(self.dim)
        n = np.linalg.norm(v)
        return (v / n if n > 0 else v).astype(np.float32)


class Pruned:
    def __init__(self, base):
        self.r = Reference(base + ".bin", base + ".tokenizer.json")
        self.dim = self.r.a.dim

    def ids(self, text):
        return self.r.ids(text)

    def pool(self, ids):
        return self.r.pool(ids)


def embed_all(model, rows, n_body, mode="pooled"):
    heads = [((r["sender_name"] or "") + "\n" + r["subject"])[:HEAD_CHARS] for r in rows]
    bodies = [(r["text"] or "")[: n_body * BODY_CHARS_PER_TOKEN] for r in rows]
    out = []
    for h, b in zip(heads, bodies):
        hi = model.ids(h)[:HEAD_TOKENS]
        bi = model.ids(b)[:n_body]
        if mode == "pooled":
            out.append(model.pool(hi + bi))
        else:
            out.append(np.concatenate([model.pool(hi), model.pool(bi)]))
    return np.stack(out)


def fit(x, y, c):
    m = LogisticRegression(C=c, max_iter=3000)
    m.fit(x, y)
    return m


def scores(true, pred, labels):
    out = {}
    f1s = []
    for k in labels:
        tp = sum(1 for t, p in zip(true, pred) if t == k and p == k)
        fp = sum(1 for t, p in zip(true, pred) if t != k and p == k)
        fn = sum(1 for t, p in zip(true, pred) if t == k and p != k)
        prec = tp / (tp + fp) if tp + fp else 1.0
        rec = tp / (tp + fn) if tp + fn else 1.0
        f1 = 2 * prec * rec / (prec + rec) if prec + rec else 0.0
        if tp + fn:
            f1s.append(f1)
        out[k] = (prec, rec, tp, fp, fn)
    acc = sum(1 for t, p in zip(true, pred) if t == p) / len(true)
    return acc, float(np.mean(f1s)), out


def report(name, rows, probs, out):
    """Kind-level accuracy and macro-F1, per kind P/R, booking type, and
    the hard cases."""
    kp = class_probs_to_kinds(probs)
    pred = [KINDS[i] for i in kp.argmax(1)]
    true = [kind_of(r["label"]) for r in rows]
    acc, f1, per = scores(true, pred, KINDS)
    typed = [(r, p) for r, p in zip(rows, probs) if r["type"]]
    bidx = [CLASSES.index(c) for c in CLASSES if c in BOOKING]
    type_right = sum(1 for r, p in typed if CLASSES[bidx[int(np.argmax(p[bidx]))]] == r["type"])
    # Bookings at the app's threshold (0.8).
    sure = kp[:, KINDS.index("booking")] >= 0.8
    btrue = np.array([t == "booking" for t in true])
    tp, fp, fn = int((sure & btrue).sum()), int((sure & ~btrue).sum()), int((~sure & btrue).sum())
    # Promotions and tours (the multilingual set's hard negatives) read as bookings.
    hard = [
        i
        for i, r in enumerate(rows)
        if (r["source"] == "multilingual" and r["label"] == "none" and r["bulk"])
        or r["label"] == "marketing"
        or (r.get("hard") and kind_of(r["label"]) != "booking")
    ]
    hard_fp = sum(1 for i in hard if pred[i] == "booking")
    line = {
        "name": name,
        "n": len(rows),
        "accuracy": round(acc, 3),
        "macro_f1": round(f1, 3),
        "per_kind": {k: [round(v[0], 2), round(v[1], 2), v[2], v[3], v[4]] for k, v in per.items()},
        "booking_type": f"{type_right}/{len(typed)}",
        "booking_at_0.8": {"P": round(tp / (tp + fp), 2) if tp + fp else 1.0, "R": round(tp / (tp + fn), 2) if tp + fn else 1.0, "tp": tp, "fp": fp, "fn": fn},
        "promos_as_booking": f"{hard_fp}/{len(hard)}",
    }
    out.append(line)
    return line


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--mail", required=True)
    ap.add_argument("--asset", action="append", default=[], help="asset path without .bin")
    ap.add_argument("--full", default=None, help="the base model's folder")
    ap.add_argument("--n-body", default="32,64,128,256")
    ap.add_argument("--c", type=float, default=None)
    ap.add_argument("--save", default=None)
    ap.add_argument("--json", default=None)
    ap.add_argument("--test", default=None, help="test on this file instead (same fields); prints aggregates only")
    args = ap.parse_args()
    with open(args.mail) as f:
        rows = [json.loads(line) for line in f]
    train = [r for r in rows if r["split"] == "train"]
    test = [r for r in rows if r["split"] == "eval"]
    if args.test:
        with open(args.test) as f:
            test = [json.loads(line) for line in f]
    for r in test:
        if not r.get("type") and r["label"] in BOOKING:
            r["type"] = r["label"]
    groups = {
        "held-out (en/de/fr)": [i for i, r in enumerate(test) if r["source"] != "multilingual"],
        "multilingual": [i for i, r in enumerate(test) if r["source"] == "multilingual"],
        "all": list(range(len(test))),
    }
    if args.test:
        groups = {
            "test": list(range(len(test))),
            "test: not English": [i for i, r in enumerate(test) if r.get("lang")],
            "test: hard negatives": [i for i, r in enumerate(test) if r.get("hard")],
        }
    for lang in sorted({r["lang"] for r in test if r.get("lang")}) if not args.test else []:
        groups["ml:" + lang] = [i for i, r in enumerate(test) if r.get("lang") == lang]
    ytr = [CLASSES.index(r["label"]) for r in train]
    xf_tr, xf_te = features(train), features(test)
    model_probs = np.array([r["model"] for r in test])
    results = []

    def evaluate(name, probs):
        for g, idx in groups.items():
            report(f"{name} | {g}", [test[i] for i in idx], probs[idx], results)

    evaluate("MailModel (today)", model_probs)
    t = time.time()
    m = fit(xf_tr, ytr, 30.0)
    evaluate("LR on hashed features (sanity)", m.predict_proba(xf_te))

    models = []
    if args.full:
        models.append(("full 500k x 256 f32", FullModel(args.full)))
    for a in args.asset:
        models.append((os.path.basename(a), Pruned(a)))
    saved = {}
    for mname, model in models:
        for n in [int(x) for x in args.n_body.split(",")]:
            t = time.time()
            etr = embed_all(model, train, n)
            ete = embed_all(model, test, n)
            secs = time.time() - t
            for c in [args.c] if args.c else [10.0]:
                h = fit(etr, ytr, c)
                evaluate(f"{mname} N={n} emb", h.predict_proba(ete))
                x_tr = sparse.hstack([xf_tr, sparse.csr_matrix(etr)]).tocsr()
                x_te = sparse.hstack([xf_te, sparse.csr_matrix(ete)]).tocsr()
                hc = fit(x_tr, ytr, c)
                evaluate(f"{mname} N={n} emb+features", hc.predict_proba(x_te))
                saved[(mname, n)] = {"emb_head": h, "comb_head": hc, "test_emb": ete, "train_emb": etr}
            print(f"  embedded {mname} N={n} in {secs:.1f}s", file=sys.stderr)
    saved["feat_head"] = m
    for line in results:
        pk = line["per_kind"]
        print(
            f"{line['name']:<58} n={line['n']:<4} acc {line['accuracy']:.3f} mF1 {line['macro_f1']:.3f} "
            f"type {line['booking_type']:<6} book@.8 P{line['booking_at_0.8']['P']:.2f} R{line['booking_at_0.8']['R']:.2f} "
            f"promo->book {line['promos_as_booking']}  "
            + " ".join(f"{k[:4]} {v[0]:.2f}/{v[1]:.2f}" for k, v in pk.items())
        )
    if args.json:
        with open(args.json, "w") as f:
            json.dump(results, f, indent=1)
    if args.save:
        with open(args.save, "wb") as f:
            pickle.dump(saved, f)


if __name__ == "__main__":
    main()
