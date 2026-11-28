# Embedding spike: a small on-device text embedding

A time-boxed trial of one question: should Citusmail ship a small static
embedding model on the device, and how much does it help the mail
classifier (`MailModel`) and the finders on top of it? The code is
`packages/mail_embed` (the Dart embedder) and `tool/embeddings` (build,
reference, evaluation).

**Shipped in 0.6.8** in the shape recommended at the end: see
"The text embedding" in [architecture.md](architecture.md). The numbers
below are the trial's; the shipped `MailModel`'s own evaluation is
`packages/mail_sort/test/mail_model_vectors_eval_test.dart`.

**Short answer: not yet as a classifier for English mail. Yes, as the
multilingual part of the classifier and for corrections and service
grouping. It is cheap enough for low-end phones if every email is embedded
once and the vector is kept.** Details and numbers follow; the
recommendation is at the end.

## The model

| | |
| - | - |
| Base | [minishlab/potion-multilingual-128M](https://huggingface.co/minishlab/potion-multilingual-128M), revision `73908c3438cf03b6a01bcb9611d62b23d0726f08` |
| Licence | MIT (compatible with shipping in an MPL 2.0 app; keep the notice) |
| What it is | A Model2Vec static embedding distilled from BAAI/bge-m3 and trained further with Tokenlearn on C4 in 101 languages: one 256-dimension vector per vocabulary piece, an email is the mean of its pieces' vectors. No neural network runs on the device. |
| Tokenizer | bge-m3's (XLM-RoBERTa SentencePiece): Unigram over 500,353 pieces, Metaspace, the "precompiled" NFKC normaliser |
| Shipped form | 54,380 pieces x 256 dimensions, int8 per row with a float32 scale; 15.00 MB (13.0 MB gzipped) |

**Why this one.** It is the strongest multilingual static model published
(the model card puts it at 47.3 MTEB average against LaBSE's 52.1 and
42.1 for a plain Model2Vec distillation), it covers every target language
(English, Chinese Simplified and Traditional, Japanese, German, French,
Spanish, Malay) with one tokenizer, and it is MIT. Distilling our own from
`paraphrase-multilingual-MiniLM-L12-v2` (Apache 2.0) with the `model2vec`
library was the alternative; a plain distillation without Tokenlearn is
what `M2V_multilingual_output` is, and it scores five points lower on
MTEB, so it was not pursued in the time box.

**Shrinking it** (`tool/embeddings/build_asset.py`). The base is 512 MB
of float32. The build counts which pieces the base tokenizer uses on the
first 20,000 documents of one mC4 shard per language (allenai/c4 revision
`1588ec45...`, ODC-BY; Chinese also converted to Traditional with OpenCC)
and on the made-up training mail, weighting each language equally. It
keeps every single character seen (so no script falls back to "unknown"),
then the most used pieces until the 15 MB budget is spent. Pruned pieces
are not lost: the Unigram tokenizer spells such words with shorter
pieces. Of the base tokenizer's pieces on the sample, 90 to 94 % (Latin
scripts) and 97 to 99 % (CJK) are kept as they are.

The normaliser's table has 224,711 entries in the base model, 3 MB; but
tokenizers only looks up graphemes shorter than 6 UTF-8 bytes, so the
217,000 longer keys (nearly all Korean jamo sequences) never apply. The
asset carries the 7,563 that can.

Two shapes were compared at the same 15 MB:

| Asset | Pieces x dims | Held-out en/de/fr, embedding head (acc / macro-F1) | Multilingual, embedding head | Held-out, with features | Multilingual, with features |
| ----- | ------------- | --- | --- | --- | --- |
| full float32 (512 MB, upper bound) | 500k x 256 | 0.925 / 0.915 | 0.929 / 0.940 | 0.956 / 0.942 | 0.952 / 0.956 |
| **shipped** | **54k x 256 int8** | **0.938 / 0.929** | **0.917 / 0.922** | **0.950 / 0.938** | **0.929 / 0.917** |
| PCA variant | 100k x 128 int8 | 0.869 / 0.868 | 0.929 / 0.930 | 0.944 / 0.930 | 0.940 / 0.950 |

Pruning and int8 cost nothing measurable against the full model; halving
the dimensions to keep twice the vocabulary hurt English (0.87). So:
54k x 256.

## The Dart embedder

`packages/mail_embed`, pure Dart, no native code, no network, no files.
One dependency: `characters` (grapheme clusters, already in the app via
Flutter and listed as runtime in `tool/dependency_policy.txt`).

- The tokenizer is a port of what Hugging Face tokenizers does for this
  model: the precompiled normaliser over grapheme clusters (shortest key
  first, as the original does), ASCII punctuation split, white space
  folded, Metaspace, Unigram Viterbi with the unknown penalty. It works on
  UTF-8 bytes in reused buffers, with one open-addressing table of pieces
  and their prefixes (1.3 MB), built on load.
- Against the Python reference on the real model: **identical piece ids
  for 622 of 622 strings** (600 made-up emails in seven languages and 22
  edge cases: full-width, combining accents, emoji and ZWJ sequences,
  control characters, BOM, lone surrogates, Greek, Cyrillic, Arabic,
  Devanagari, Thai), and every vector at cosine 1.000000. That test
  (`test/real_asset_test.dart`) runs when given the model; CI runs the
  tests on a 5.6 KB made-up model with golden tokens and vectors.
- `embedMail` reads the sender's name and subject (at most 64 pieces)
  and the first N pieces of the body (from at most 6N characters).

## Quality

Heads are softmax regressions (scikit-learn, C = 10) trained on the same
6,249 synthetic emails `MailModel` is trained on, never on anything
else. "Embedding" uses the 256 numbers alone; "with features" adds
today's 16,384 hashed `MailModelFeatures`. Accuracy and macro-F1 are over
the six kinds (none, subscription, delivery, booking, account,
appointment; promotions count as none), by the most likely class. The
app's own threshold use is in the "bookings at 0.8" column.

### Made-up mail (held out; aggregates are reproducible)

The held-out set is the existing one (`test-data/mail` fixtures, the
classifier evaluation sample, `mail_model_heldout.dart`: 160 emails,
English, German, French) plus a new **multilingual held-out set**
(`packages/mail_sort/test/mail_model_multilingual_heldout.dart`: 84
invented emails, 12 per language in zh-Hans, zh-Hant, ja, es, ms, fr, de,
each kind once plus two look-alike promotions or tours). Neither model has
seen Chinese, Japanese or Spanish in training.

| | Held-out en/de/fr (160) acc / mF1 | Booking type | Bookings at 0.8, P / R | Multilingual (84) acc / mF1 | Booking type | Bookings at 0.8, P / R | Promotions read as bookings |
| - | - | - | - | - | - | - | - |
| MailModel today | 0.925 / 0.924 | 25/25 | 0.97 / 1.00 | 0.750 / 0.583 | 19/35 | 1.00 / **0.17** | 0/14 |
| same features, sklearn LR (unquantised) | 0.969 / 0.950 | 24/25 | 0.97 / 0.97 | 0.679 / 0.582 | 23/35 | 1.00 / 0.23 | 0/14 |
| embedding | 0.938 / 0.929 | 24/25 | 0.94 / 0.94 | 0.917 / 0.922 | 32/35 | 0.97 / 0.89 | **4/14** |
| embedding + features | 0.950 / 0.938 | 25/25 | 0.97 / 0.94 | **0.929 / 0.917** | **33/35** | 1.00 / 0.71 | **0/14** |

By language, accuracy of MailModel today, then embedding + features
(12 emails each): de 0.92 / 1.00, es 0.75 / 1.00, fr 1.00 / 1.00,
ja 0.67 / 0.83, ms 0.58 / 0.83, zh-Hans 0.67 / 1.00, zh-Hant 0.67 / 0.83.

Per kind on the multilingual set (precision / recall), today → embedding
+ features: subscription 1.00/0.57 → 1.00/1.00, delivery 1.00/0.29 →
1.00/1.00, booking 0.82/0.94 → 0.97/0.94, account 1.00/0.14 → 1.00/0.57,
appointment 1.00/0.29 → 1.00/0.86. On en/de/fr the kinds barely move;
account precision stays at 0.62 for all (the evaluation's receipts
read as account mail).

Booking type errors, all made-up held-out mail: today 16 (train→flight 4,
stay→flight 4, event→restaurant 2, restaurant→flight 2, event→flight 2,
...), embedding 4, embedding + features 2.

### Body length

Embedding + features (on the 53k build, an earlier run of the same
script), macro-F1 held-out / multilingual: N = 16: 0.926 /
0.940; 32: 0.929 / 0.944; 64: 0.938 / 0.910; 128: 0.938 / 0.917; 256 and
512: the same as 128. Embedding alone gains up to 64 to 128 (0.839 →
0.929 held-out). The made-up emails are short, so beyond 128 pieces
nothing changes; **N = 128** is the default, and the cost table below
shows that real, long bodies make N the main cost.

### Real mail (read-only, aggregates only)

140 messages of the owner's Gmail, read with the read-only search tool and
labelled by hand (labels kept outside the repository): bookings (flights,
trains, stays, car hire, events), promotions and deals (including
airline, car hire and travel-insurance offers), receipts and food
orders, telco and utility bills, account codes and sign-in alerts,
newsletters, personal mail, 14 not in English (Traditional and
Simplified Chinese, German). The text is what the app reads as a preview:
subject plus the server's snippet (about 200 characters), so forwarded
bookings show only a forward header. Fewer than the planned 300: the
time box ran out.

| | acc / mF1 | Booking type | Bookings at 0.8, P / R | Promotions and look-alikes read as bookings |
| - | - | - | - | - |
| MailModel today | **0.821 / 0.695** | 21/36 | 1.00 / 0.19 | 2/34 |
| embedding | 0.736 / 0.568 | 23/36 | 0.90 / 0.50 | 6/34 |
| embedding + features | 0.793 / 0.677 | **26/36** | 1.00 / 0.33 | **1/34** |

On real mail the synthetic-trained heads do **not** beat today's model
overall: the embedding head reads more receipts and deals as bookings or
subscriptions, and both miss forwarded bookings whose snippet is only a
forward header. The combined head types bookings better (26 vs 21 of 36;
event vs flight and stay is where today's model errs most) and reads
fewer look-alikes as bookings (1 vs 2 of 34). The sample is small and one
person's; treat these as directions, not rates.

### Corrections (nearest neighbours)

Simulation: the user marks 1 to 3 look-alike emails "not a booking"; any
other email within a cosine threshold of one of them (int8 vectors, as
stored) is judged "not a booking" too. Averaged over 300 random draws.
"Same domain" is the rule the app's learning uses today.

| Real mail, 3 corrections | Precision | Judged per draw | Bookings wrongly caught per draw | From other senders |
| - | - | - | - | - |
| same domain | 0.84 | 5.1 | 0.79 | 0 |
| cosine ≥ 0.6 | 0.93 | 2.8 | 0.21 | 0 |
| cosine ≥ 0.7 | **1.00** | 0.8 | 0.00 | 0 |
| cosine ≥ 0.8 | 1.00 | 0.3 | 0.00 | 0 |

With one correction: same domain 0.90, cosine ≥ 0.6 0.95, ≥ 0.7 1.00.
On the made-up held-out set (14 look-alikes from 14 different senders,
some sharing a domain with that sender's real bookings) the same-domain
rule is right 0.56 of the time and catches 13 bookings per 3 corrections;
cosine ≥ 0.7 judges nothing at all, wrong or right.

So the vectors do what "same domain" should have done: they tell a
sender's promotions from the same sender's bookings (a car-hire firm's
"earn free days" from its reservations), with no wrong catches at 0.7.
They do **not** carry a correction across senders at a safe threshold:
look-alikes from other companies are below 0.6.

### Services of one company

21 telco emails: a postpaid bill and its service letters (6) and the same
group's SIM-only prepaid brand (15: receipts, plan changes, codes,
support tickets). By sender name and subject only, every email's nearest
neighbour is of its own service (21/21); mean cosine within the groups
0.73 and 0.58, between them 0.11 (highest 0.29). With the body as well
19/21 (the support mail reads like the bills). The vectors separate the
two services clearly. (Here they also have different domains; the
embedding never sees the domain, so the test holds for names and subject
templates alone.)

## Cost on the device

Measured in this container (4 cores, Intel Xeon 2.1 GHz), one isolate,
`dart compile exe` (AOT, as a release build) and `dart run` (JIT). The
container was shared (load average 10 to 16 during the runs), so these
are on the slow side.

| | AOT | JIT |
| - | - | - |
| One email, N = 128, long body (138 pieces) | **171 µs** (5,860/s) | 206 µs |
| One email, N = 64, long body | 83 µs | 93 µs |
| One email, N = 256, long body | 332 µs | 410 µs |
| One email as written (68 pieces) | 57 µs | 81 µs |
| Tokenizing 768 characters alone | 93 µs | 99 µs |
| Head, 12 classes x 256, int8 | 13 µs | 8 µs |
| Nearest 3 of 300 stored vectors, int8 | 164 µs | 169 µs |
| Load: read file / parse / piece table / normaliser table | 8-27 / 0.1 / 7-24 / 7-15 ms | 15 / 9 / 102 / 29 ms |
| Resident memory with the model loaded | +18 MB | |

Tokenizing is three quarters of the cost; pooling is 256 multiply-adds
per piece into a reused buffer. Per email the embedder allocates the
result (a 256-float list), two short strings (the head, the body's
prefix), two list views, and one grapheme iterator per stretch of
non-ASCII text (a Chinese body is one stretch); nothing per character or
piece (by reading the code; allocations were not profiled).

**A low-end Android phone**, assumed 4 to 6 times slower per core than
this container (a Cortex-A53/A55 class core at 1.8 to 2 GHz, AOT):

- one email at N = 128: about **0.85 ms** (0.7 to 1.0);
- 100 new emails a day: about **0.1 s of CPU a day**, plus loading the
  model when first needed (about 0.1 to 0.3 s each time it is loaded);
- a backfill of 30,000 emails: about **25 s of embedding** (20 to 30 s);
  reading and decoding the bodies from the encrypted store costs more
  than that, so about one to two minutes of CPU, done while charging;
- storage: 256 bytes per email, 7.7 MB for 30,000;
- head: well under 0.1 ms an email; corrections over 300 vectors: about
  1 ms an email.

## Where it helps and where it doesn't

Helps:

- **Languages the rules and today's model don't know.** Zero-shot, from
  English, German and French training mail: multilingual accuracy 0.75 →
  0.93, booking recall at the app's threshold 0.17 → 0.71 (0.89 with the
  embedding alone), deliveries 0.29 → 1.00, subscriptions 0.57 → 1.00.
- **The type of a booking** (event vs flight vs stay vs train): 16 → 2
  errors on made-up mail, 15 → 10 on real mail.
- **Corrections that stick to the right mail:** precision 0.84 → 1.00
  against "same domain", and no booking from the same sender caught.
- **Telling two services of one company apart** by sender name and
  subject.

Doesn't (yet):

- **English and German classification overall**: no better than today's
  hashed features on made-up mail (0.925 → 0.950, inside the noise of 160
  emails; a converged LR on the same features already reaches 0.969),
  and worse alone on real mail (0.82 → 0.74). Heads trained only on
  synthetic templates do not transfer to real mail better than the
  hashed features do.
- **Promotions** on its own: the embedding alone reads 4 of 14 made-up
  and 6 of 34 real look-alikes as bookings; only with today's features
  does that drop to 0 and 1.
- **Corrections across senders**: a correction does not reach look-alike
  mail from other companies at a safe threshold.
- **Forwarded bookings** with nothing but a forward header in the
  preview: neither model has anything to read.

## Recommended integration

If it ships, ship it in this shape.

1. **Where it runs.** In the store-reader isolate (`StoreReader.isolate`,
   `app/lib/src/services/store_reader.dart`), never on the UI isolate and
   never at app start. The model is loaded on the first task that needs
   it (the isolate calls `rootBundle.load` itself through
   `BackgroundIsolateBinaryMessenger`, so the 15 MB never pass through
   the UI isolate), kept
   while tasks come, and dropped after a few minutes idle; reloading
   costs about 25 to 60 ms here. Flutter assets cannot be memory-mapped
   from Dart without FFI, so the 15 MB live in the isolate's heap while
   loaded (+18 MB resident); the format is laid out for views, not
   copies, so mapping (FFI `mmap` over the APK's uncompressed asset)
   stays possible later without a format change.
2. **Do the work once.** Embed each email once, when it is stored or its
   body arrives, at N = 128 (head 64), and keep the int8 vector (256 B)
   in a new column of the encrypted store, with the model's name and
   format version so a new model re-embeds lazily. Never recompute on
   read. New mail: the sync worker's write already has the text; embed
   there in the same `WriteSteps` transaction (a batch of 25 emails is
   about 4 ms here, about 20 ms on a low-end phone, so cap batches by
   time like `WriteSteps` does, about 8 ms).
3. **Backfill for battery.** A background task over the emails without a
   vector, newest first, in time-boxed batches (about 8 ms of work, then
   yield, as `WriteSteps` does), so the UI and sync are never starved.
   On Android, run it from WorkManager (`BackgroundSyncWorker` already
   uses it) with `setRequiresCharging(true)`,
   `setRequiresBatteryNotLow(true)` and, ideally,
   `setRequiresDeviceIdle(true)`; none needs a new permission. Before
   each batch, stop if `PowerManager.isPowerSaveMode()` is on (no
   permission). On desktops, run the backfill while the app is open
   and the machine is on mains power (Linux UPower over the session
   D-Bus the app already uses; Windows `GetSystemPowerStatus`).
   Without vectors everything still works as today.
4. **How the head combines with the rules.** Not a new classifier: add
   the 256 embedding numbers as features of `MailModel` (one softmax over
   hashed features and embedding, retrained offline on the synthetic mail
   plus more invented multilingual mail, shipped as today's int8 weights:
   about 3 KB more). The rules keep deciding what they recognise; the
   model adds what they miss above the per-kind thresholds, as today. Use
   it first where it clearly wins: mail not in English/German/French
   (by script or by the hashed features' low confidence) and the type of
   a booking.
5. **Corrections.** Keep the user's corrected emails' vectors (a few
   hundred at most, brute force, about 1 ms per email on a low-end
   phone). A new email within cosine 0.7 of a "not a booking" correction
   is not a booking. Replace "same domain" with "same domain and cosine
   ≥ 0.6" (or the vector alone at ≥ 0.7): fewer wrong catches, no
   reach lost.
6. **Service grouping.** Within one company, split items (subscriptions,
   bills) into services by clustering the sender name plus subject
   vectors (cosine ≥ about 0.5 within, under 0.3 between in the trial),
   so a postpaid bill and a prepaid brand stop merging.
7. **Shipping the asset.** Bundled with the app (the no-network policy
   rules out a first-run download): 15 MB, 13 MB compressed in the
   package. Built by `tool/embeddings/build_asset.py` from pinned inputs;
   the manifest's sha256 is checked by a test; MIT notice added to
   `NOTICE.md`. On Android, mark it `noCompress` if it is to be mapped.

## Risks

- **Download size**: +13 MB compressed (+15 MB installed) for every user,
  for gains mostly in non-English mail.
- **Synthetic training**: the heads learn the generator's templates. Real
  mail gains need more varied invented mail per class and language; the
  real-mail numbers here are from 140 messages of one mailbox.
- **Promotions**: an embedding-only head is fooled by deals that read like
  bookings; it must stay combined with the hashed features and the rules.
- **Tokenizer drift**: the Dart port matches Hugging Face tokenizers 0.23
  exactly on the tests; a future model with another normaliser or
  pre-tokenizer needs the port and the golden tests updated together.
  Grapheme rules come from `characters`, whose Unicode version can differ
  from Rust's for new emoji (only the normaliser's < 6-byte lookups depend
  on it).
- **Memory on small phones**: +18 MB while loaded; it must be dropped when
  idle and never loaded on the UI isolate.
- **Licences**: MIT model, ODC-BY sample (counts only; no text ships),
  Apache-2.0 OpenCC at build time only. Ship the MIT notice.
- **Privacy**: vectors are derived from mail and leak some of its
  content; they belong in the encrypted store with the mail, are deleted
  with it, and never leave the device.

## Reproducing

`tool/embeddings/README.md` has every command. The asset's sha256 for the
build described here:
`65cffda0be2a445a8e5859c3a8aee14d84316ea1cf50355ac68c15c17757a6a5`.
