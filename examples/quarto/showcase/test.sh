#!/usr/bin/env bash
set -euo pipefail
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cp input.qmd references.bib "$tmp/"
(cd "$tmp" && quarto render input.qmd --to json --no-execute >/dev/null)
diff -u expected.lean <(pandoc --from=json --to=../../../filters/verso.lua --standalone "$tmp/input.json")
diff -u blueprint-expected.lean <(pandoc --from=json --to=../../../filters/verso-blueprint.lua --standalone "$tmp/input.json")
