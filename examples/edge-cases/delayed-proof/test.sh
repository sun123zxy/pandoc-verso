#!/usr/bin/env bash
set -euo pipefail

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# 1. Markdown golden + warning checks
diff -u blueprint-expected.verso \
  <(pandoc --from=markdown --to=../../../filters/verso-blueprint.lua input.md 2>"$tmp/md.err")
grep -qF "extra proof for already-proved statement 'thm-main'; keeping as div" "$tmp/md.err"
grep -qF "extra proof for already-proved statement 'thm-attr'; keeping as div" "$tmp/md.err"
grep -qF "proof 'of' target 'thm-missing' is not a preceding statement; keeping as div" "$tmp/md.err"
grep -qF "detached proof has no immediately preceding unproved statement; keeping as div" "$tmp/md.err"
grep -qF "duplicate statement 'thm-main'; keeping as div" "$tmp/md.err"
[ "$(wc -l < "$tmp/md.err")" -eq 5 ]

# 2. LaTeX roundtrip (\begin{proof}[Proof of Theorem~\ref{...}] + prefix-less label)
pandoc --from=latex --to=../../../filters/verso-blueprint.lua input.tex \
  >"$tmp/tex.verso" 2>"$tmp/tex.err"
[ ! -s "$tmp/tex.err" ]
grep -qF ':::proof "lem:aux"' "$tmp/tex.verso"
grep -qF ':::proof "thm:main"' "$tmp/tex.verso"
grep -qF ':::proof "main_result"' "$tmp/tex.verso"
grep -qF '{bpref "main_result"}' "$tmp/tex.verso"

# 3. Quarto roundtrip (## Proof of @thm-main + of="lem-helper")
cp input.qmd "$tmp/"
(cd "$tmp" && quarto render input.qmd --to json --no-execute >/dev/null)
pandoc --from=json --to=../../../filters/verso-blueprint.lua "$tmp/input.json" \
  >"$tmp/qmd.verso" 2>"$tmp/qmd.err"
[ ! -s "$tmp/qmd.err" ]
grep -qF ':::proof "thm-main"' "$tmp/qmd.verso"
grep -qF ':::proof "lem-helper"' "$tmp/qmd.verso"
