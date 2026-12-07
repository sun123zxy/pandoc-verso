#!/usr/bin/env bash
set -euo pipefail
diff -u expected.lean <(pandoc --from=latex --standalone --to=../../../filters/verso.lua input.tex)
diff -u blueprint-expected.lean <(pandoc --from=latex --standalone --to=../../../filters/verso-blueprint.lua input.tex)
