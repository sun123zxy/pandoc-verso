#!/usr/bin/env bash
set -euo pipefail
diff -u expected.verso <(pandoc --from=json --to=../../../filters/verso.lua input.json)
diff -u blueprint-expected.verso <(pandoc --from=json --to=../../../filters/verso-blueprint.lua input.json)
