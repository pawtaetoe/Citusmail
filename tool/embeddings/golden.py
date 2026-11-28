# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.
#
# Golden tokens and vectors from the Python reference, for the Dart
# embedder's tests:
#
#   .venv/bin/python -I tool/embeddings/golden.py --asset <dir>/mail-embed-54k-256d \
#       [--mail <made-up mail.jsonl>] --out <dir>/golden.json
#
# The Hugging Face tokenizer (pruned tokenizer.json) gives the ids; the
# plain-Python one must agree with it on every string, or this fails.
# Then packages/mail_embed/test/real_asset_test.dart compares the Dart
# embedder with it (MAIL_EMBED_ASSET=<dir>/mail-embed-...bin).
import argparse
import hashlib
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from reference import Reference  # noqa: E402

EDGE_CASES = [
    "Ｈｅｌｌｏ\u3000ＷＯＲＬＤ！ ①②③ ﬁnance ㍿ ㌔ ｶﾀｶﾅ",
    "e\u0301te\u0301 cafe\u0301 Ａ\u0301",
    "  lots   of\t\tspace\n\nnewlines  \r\nCRLF\r\n",
    "😀👍🏽 family 👨\u200d👩\u200d👧 flags 🇩🇪🇫🇷 ❤️ ☺️",
    "한국어 텍스트 가 jamo",
    "x\u200by zero width \u00a0nbsp\u2003em\u3000ideo \u0085nel\u2028ls",
    "",
    "   ",
    "▁starts with the mark",
    "a\x00b\x07c\x1cd\x1fe\x7f",
    "Ελληνικά Русский العربية हिन्दी ไทย",
    "URL https://example.com/a?b=c&d=e#f <tag> [x] {y} ~z~ 100% $5 #1 @me",
    "您的订单已发货，预计明天送达。",
    "您的訂單已出貨，預計明天送達。",
    "ご予約ありがとうございます。チェックインは15時からです。",
    "Ihre Buchungsbestätigung für Zürich – Straße, Größe, Maß",
    "Votre réservation est confirmée : départ à 7h45, arrivée à 9h12.",
    "Su reserva está confirmada. ¡Gracias! ¿Algo más?",
    "Tempahan anda telah disahkan. Terima kasih kerana memilih kami.",
    "\ud83d lone surrogate \udc00 here",
    "ＡＢＣ１２３ｱｲｳ\u3000全角",
    "ﷺ ﬀ ﬃ Ⅻ ⅷ ½ ¼ ² ³ ™ ℃ №",
]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--asset", required=True, help="asset path without .bin")
    ap.add_argument("--mail", default=None)
    ap.add_argument("--limit", type=int, default=400)
    ap.add_argument("--body-tokens", type=int, default=128)
    ap.add_argument("--out", required=True)
    args = ap.parse_args()
    tok = args.asset + ".tokenizer.json"
    r = Reference(args.asset + ".bin", tok if os.path.exists(tok) else None)
    texts = list(EDGE_CASES)
    mails = []
    if args.mail:
        with open(args.mail) as f:
            rows = [json.loads(line) for line in f]
        evals = [x for x in rows if x["split"] == "eval"]
        trains = [x for x in rows if x["split"] == "train"][:: max(1, len(rows) // args.limit)]
        for x in (evals + trains)[: args.limit]:
            texts.append(x["embed_text"])
            mails.append(x)
    cases = []
    bad = 0
    for t in texts:
        safe = t.encode("utf-16", "surrogatepass").decode("utf-16", "replace")
        ids = r.ids(safe)
        if r.hf is not None and r.ids(safe, plain=True) != ids:
            bad += 1
        cases.append({"text": t, "ids": ids, "vector": [round(float(v), 7) for v in r.pool(ids)]})
    mail_cases = []
    for x in mails:
        v = r.embed_mail(x["sender_name"], x["subject"], x["text"], args.body_tokens)
        mail_cases.append(
            {
                "sender_name": x["sender_name"],
                "subject": x["subject"],
                "body": x["text"],
                "body_tokens": args.body_tokens,
                "vector": [round(float(f), 7) for f in v],
            }
        )
    with open(args.asset + ".bin", "rb") as f:
        sha = hashlib.sha256(f.read()).hexdigest()
    with open(args.out, "w") as f:
        json.dump({"asset_sha256": sha, "texts": cases, "mails": mail_cases}, f)
    print(f"{len(cases)} texts, {len(mail_cases)} emails; plain vs Hugging Face mismatches: {bad}")
    if bad:
        sys.exit(1)


if __name__ == "__main__":
    main()
