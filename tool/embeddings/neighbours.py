# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.
#
# Two nearest-neighbour checks over the mail embeddings, printing
# aggregate numbers only (never an email):
#
# 1. Corrections: the user marks 1-3 emails "not a booking"; every other
#    email whose vector is within a cosine threshold of one of them is
#    judged "not a booking" too. Precision (how many of those judged truly
#    are not bookings), reach (how many of the other look-alike
#    non-bookings are caught) and bookings wrongly caught, averaged over
#    random draws; next to the rule the app has today, "same sender
#    domain".
# 2. Services (if rows carry a "svc" field): do two services of one
#    company (a postpaid bill and a prepaid brand, say) fall apart by
#    sender name and subject alone? Leave-one-out nearest-neighbour
#    accuracy and the cosine margin between the groups.
#
#   .venv/bin/python -I tool/embeddings/neighbours.py --asset <dir>/mail-embed-54k-256d \
#       --mail <mail.jsonl> [--held-out]
import argparse
import json
import os
import random
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from eval_heads import kind_of  # noqa: E402
from reference import Reference  # noqa: E402


def quantise(v):
    m = np.abs(v).max(axis=1, keepdims=True)
    m[m == 0] = 1
    return np.rint(v * 127 / m).astype(np.int32)


def cosines(q):
    """Cosine of every pair, from int8 vectors as the app keeps them."""
    n = np.sqrt((q * q).sum(1)).astype(np.float64)
    n[n == 0] = 1
    g = (q @ q.T) / np.outer(n, n)
    return g


def corrections(rows, cos, domains, trials, seed):
    rng = random.Random(seed)
    booking = np.array([kind_of(r["label"]) == "booking" for r in rows])
    hard = [
        i
        for i, r in enumerate(rows)
        if not booking[i]
        and (r["label"] == "marketing" or r.get("hard") or (r.get("source") == "multilingual" and r.get("bulk")))
    ]
    if len(hard) < 4:
        print("  too few look-alike non-bookings")
        return
    print(f"  {len(rows)} emails: {int(booking.sum())} bookings, {len(hard)} look-alike non-bookings "
          "(promotions, deals, food orders, codes)")
    for k in (1, 2, 3):
        res = {}
        for _ in range(trials):
            picked = rng.sample(hard, k)
            others = [i for i in range(len(rows)) if i not in picked]
            near = cos[np.ix_(others, picked)].max(1)
            same = np.array([domains[i] in {domains[p] for p in picked} for i in others])
            rest_hard = [j for j, i in enumerate(others) if i in hard]
            for name, judged in [("same domain", same)] + [(f"cos >= {t:.2f}", near >= t) for t in (0.6, 0.7, 0.8, 0.9)]:
                b = booking[others]
                tp = int((judged & ~b).sum())
                fp = int((judged & b).sum())
                reach = float(judged[rest_hard].mean()) if rest_hard else 0.0
                other_domain = int((judged & ~same & ~b).sum())
                a = res.setdefault(name, [0, 0, 0.0, 0])
                a[0] += tp
                a[1] += fp
                a[2] += reach
                a[3] += other_domain
        print(f"  {k} correction(s), {trials} draws:")
        for name, (tp, fp, reach, od) in res.items():
            prec = tp / (tp + fp) if tp + fp else float("nan")
            print(f"    {name:<12} precision {prec:.2f}  judged/draw {(tp + fp) / trials:5.1f}  "
                  f"bookings caught/draw {fp / trials:4.2f}  reach {reach / trials:.2f}  "
                  f"from other senders/draw {od / trials:4.1f}")


def services(rows, vecs):
    idx = [i for i, r in enumerate(rows) if r.get("svc")]
    if not idx:
        return
    labels = [rows[i]["svc"] for i in idx]
    names = sorted(set(labels))
    q = quantise(vecs[idx])
    cos = cosines(q)
    np.fill_diagonal(cos, -2)
    right = sum(1 for a in range(len(idx)) if labels[int(cos[a].argmax())] == labels[a])
    np.fill_diagonal(cos, 1)
    lab = np.array(labels)
    within = [cos[np.ix_(lab == s, lab == s)][~np.eye((lab == s).sum(), dtype=bool)] for s in names]
    between = cos[np.ix_(lab == names[0], lab == names[1])] if len(names) == 2 else np.array([0.0])
    print(f"  {len(idx)} emails, {', '.join(f'{s}: {labels.count(s)}' for s in names)}")
    print(f"    nearest neighbour is the same service: {right}/{len(idx)}")
    for s, w in zip(names, within):
        print(f"    within {s}: mean cosine {w.mean():.2f}, lowest {w.min():.2f}")
    print(f"    between: mean cosine {between.mean():.2f}, highest {between.max():.2f}")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--asset", required=True)
    ap.add_argument("--mail", required=True)
    ap.add_argument("--held-out", action="store_true", help="only the held-out made-up mail")
    ap.add_argument("--trials", type=int, default=300)
    ap.add_argument("--seed", type=int, default=7)
    args = ap.parse_args()
    r = Reference(args.asset + ".bin", args.asset + ".tokenizer.json")
    with open(args.mail) as f:
        rows = [json.loads(line) for line in f]
    if args.held_out:
        rows = [x for x in rows if x.get("split") == "eval"]
    for x in rows:
        x.setdefault("sender_name", x.get("n"))
        x.setdefault("subject", x.get("s"))
        x.setdefault("text", x.get("t"))
        x.setdefault("label", x.get("l"))
        a = x.get("address") or x.get("a") or ""
        x["_domain"] = x.get("domain") or ".".join(a.split("@")[-1].split(".")[-2:])
    vecs = np.stack([r.embed_mail(x["sender_name"], x["subject"], x["text"]) for x in rows])
    q = quantise(vecs)
    print("Corrections ('not a booking'), email vectors:")
    corrections(rows, cosines(q), [x["_domain"] for x in rows], args.trials, args.seed)
    print("Services, by sender name and subject only:")
    head = np.stack([r.embed((x["sender_name"] or "") + "\n" + x["subject"]) for x in rows])
    services(rows, head)
    print("Services, whole email:")
    services(rows, vecs)


if __name__ == "__main__":
    main()
