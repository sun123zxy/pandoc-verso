#!/usr/bin/env bash
set -euo pipefail

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cp input.qmd "$tmp/"
(cd "$tmp" && quarto render input.qmd --to latex --no-execute >/dev/null)

for writer in verso.lua verso-blueprint.lua; do
  pandoc --from=latex --to="../../../filters/$writer" --standalone "$tmp/input.tex" \
    >"$tmp/out.lean" 2>"$tmp/err.txt"
  grep -qF "duplicate anchor id 'thm-main' dropped" "$tmp/err.txt"
  grep -qF "duplicate anchor id 'exm-zero' dropped" "$tmp/err.txt"
  ! grep -qF '{span "thm-main"}' "$tmp/out.lean"
  ! grep -qF '{span "exm-zero"}' "$tmp/out.lean"
done
