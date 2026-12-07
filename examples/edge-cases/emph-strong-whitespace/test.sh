#!/usr/bin/env bash
set -euo pipefail
diff -u expected.verso <(pandoc --from=json --to=../../../filters/verso.lua input.json)
