#!/usr/bin/env bash
set -euo pipefail
! out=$(pandoc --from=json --to=../../../filters/verso.lua input.json 2>&1 >/dev/null)
grep -qF -f expected.err <<< "$out"
