#!/usr/bin/env bash
set -euo pipefail
! out=$(pandoc --from=markdown --to=../../../filters/verso-blueprint.lua input.md 2>&1 >/dev/null)
grep -qF -f blueprint-expected.err <<< "$out"
