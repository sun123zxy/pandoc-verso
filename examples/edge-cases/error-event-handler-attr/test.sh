#!/usr/bin/env bash
set -euo pipefail
! out=$(pandoc --from=markdown --to=../../../filters/verso.lua input.md 2>&1 >/dev/null)
grep -qF -f expected.err <<< "$out"
