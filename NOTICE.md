# Third-party notices

The app's source code is licensed under the [Mozilla Public License 2.0](LICENSE).
It includes the following third-party data and libraries:

## WHATWG Encoding Standard

Character set tables and labels in
`packages/mail_protocol/lib/src/charset/whatwg_data.g.dart`, generated from
`tool/third_party/whatwg/`.

- Source: https://encoding.spec.whatwg.org/
- Copyright © WHATWG (Apple, Google, Mozilla, Microsoft)
- Licence: [Creative Commons Attribution 4.0 International](https://creativecommons.org/licenses/by/4.0/)
- Changes: the indexes are repacked (delta-encoded and compressed) for
  embedding; the mappings are unchanged.

## Public Suffix List

The table of domain endings in
`packages/mail_trust/lib/src/generated/public_suffixes.g.dart`, generated
from `tool/third_party/publicsuffix/`.

- Source: https://publicsuffix.org/
- Licence: [Mozilla Public License 2.0](https://mozilla.org/MPL/2.0/)
- Changes: comments removed; the rules are unchanged.

## SQLite and SQLite3MultipleCiphers

Bundled as a native library by `package:sqlite3` (see the root
`pubspec.yaml`).

- SQLite: https://sqlite.org, dedicated to the public domain.
- SQLite3MultipleCiphers: https://github.com/utelle/SQLite3MultipleCiphers,
  Copyright © Ulrich Telle, MIT License. It includes cipher implementations
  under their own permissive licences; see the upstream LICENSE file.
- `package:sqlite3`: https://github.com/simolus3/sqlite3.dart,
  Copyright © Simon Binder, MIT License.

## potion-multilingual-128M (on-device text embedding)

The model in `app/assets/models/mail-embed-54k-256d.bin`, which the app
uses on the device to tell what an email is about in any language
(docs/architecture.md). Built by `tool/embeddings/build_asset.py`; its
sources, revisions and sha256 are in
`app/assets/models/mail-embed-54k-256d.manifest.json`, checked in CI.

- Source: https://huggingface.co/minishlab/potion-multilingual-128M,
  revision `73908c3438cf03b6a01bcb9611d62b23d0726f08`, by the Minish Lab
  (Stephan Tulkens, Thomas van Dongen); a Model2Vec distillation of
  BAAI/bge-m3 (MIT), whose tokenizer it keeps.
- Licence: [MIT License](app/assets/models/LICENSE.txt)
- Changes: the vocabulary is cut to 54,380 pieces (by how often each is
  used in the first documents of one shard per language of
  [allenai/c4](https://huggingface.co/datasets/allenai/c4), ODC-BY 1.0,
  and in the made-up training mail; only counts are used, no text is
  included), rows quantised to 8 bits with a scale each, and repacked.

## Phosphor Icons

The app's icons, `app/assets/fonts/Phosphor/Phosphor.ttf` (Regular) and
`app/assets/fonts/PhosphorFill/Phosphor-Fill.ttf`, unmodified, taken from
the `phosphor_flutter` 2.1.0 package (the app does not depend on it).

- Source: https://github.com/phosphor-icons
- Copyright © 2020-2021 Phosphor Icons
- Licence: [MIT License](app/assets/fonts/Phosphor/LICENSE.txt)

## IBM Plex Sans

The app's typeface, in `app/assets/fonts/IBMPlexSans/` (Regular, Italic,
Medium, SemiBold and Bold), unmodified.

- Source: https://github.com/IBM/plex
- Copyright © 2017 IBM Corp., with Reserved Font Name "Plex"
- Licence: [SIL Open Font License 1.1](app/assets/fonts/IBMPlexSans/OFL.txt)

The same family's condensed width, in
`app/assets/fonts/IBMPlexSansCondensed/` (Medium, SemiBold and Bold),
unmodified, under the same copyright and
[licence](app/assets/fonts/IBMPlexSansCondensed/OFL.txt).

The website (`site/`) uses IBM's own Latin-1 web subsets of the same font
(Regular, SemiBold and Bold, from the `@ibm/plex-sans` package), also
unmodified, in `site/static/fonts/` with their licence.
