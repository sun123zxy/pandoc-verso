#!/usr/bin/env bash
set -euo pipefail

for pair in "verso.lua:expected.lean" "verso-blueprint.lua:blueprint-expected.lean"; do
  writer="../../../filters/${pair%%:*}"
  expected="${pair##*:}"
  err=$(mktemp)
  trap 'rm -f "$err"' EXIT
  diff -u "$expected" <(pandoc --from=latex --to="$writer" --standalone input.tex 2>"$err")
  grep -qF "duplicate anchor id 'thm-main' dropped" "$err"
  grep -qF "duplicate anchor id 'exm-zero' dropped" "$err"
  rm -f "$err"
done
