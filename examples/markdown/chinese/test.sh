#!/usr/bin/env bash
set -euo pipefail
diff -u expected.verso <(pandoc --from=markdown --to=../../../filters/verso.lua input.md)
