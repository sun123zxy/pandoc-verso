#!/usr/bin/env bash
set -euo pipefail
diff -u expected.lean <(pandoc --from=markdown --to=../../../filters/verso.lua --standalone < input.md)
