#!/usr/bin/env bash
set -euo pipefail

err=$(mktemp)
trap 'rm -f "$err"' EXIT
diff -u blueprint-expected.verso <(pandoc --from=markdown --to=../../../filters/verso-blueprint.lua input.md 2>"$err")
[ "$(grep -cF "detached proof has no immediately preceding unproved statement; keeping as div" "$err")" -eq 4 ]
