#!/bin/sh
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.
#
# Checks that the bundled embedding model is the one its manifest
# describes (size and sha256), so a changed or truncated file never ships.
# Run from the repository root: tool/embeddings/check_asset.sh
set -eu

dir=app/assets/models
manifest="$dir/mail-embed-54k-256d.manifest.json"

field() {
  sed -n "s/^  \"$1\": \"*\([^\",]*\)\"*,*$/\1/p" "$manifest"
}

file="$dir/$(field file)"
want_sha="$(field sha256)"
want_bytes="$(field bytes)"
if [ -z "$want_sha" ] || [ -z "$want_bytes" ]; then
  echo "error: $manifest has no sha256 or bytes" >&2
  exit 1
fi
if [ ! -f "$file" ]; then
  echo "error: $file is missing" >&2
  exit 1
fi
bytes="$(wc -c < "$file" | tr -d ' ')"
sha="$(sha256sum "$file" | cut -d ' ' -f 1)"
if [ "$bytes" != "$want_bytes" ] || [ "$sha" != "$want_sha" ]; then
  echo "error: $file is $bytes bytes, sha256 $sha;" >&2
  echo "       the manifest says $want_bytes bytes, sha256 $want_sha" >&2
  exit 1
fi
echo "$file: $bytes bytes, sha256 $sha (as in the manifest)"
