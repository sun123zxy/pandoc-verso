#!/usr/bin/env bash
set -euo pipefail
diff -u blueprint-expected.verso <(pandoc --from=json --to=../../../filters/verso-blueprint.lua input.json)
