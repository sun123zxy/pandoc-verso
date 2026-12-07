#!/usr/bin/env bash
set -euo pipefail
source "${COMMON_SH:-$(cd "$(dirname "$0")" && pwd)/../../common.sh}"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cp input.qmd references.bib "$tmp/"
(cd "$tmp" && quarto render input.qmd --to json --no-execute >/dev/null)
check_golden "$VERSO_WRITER" expected.lean --from=json --standalone "$tmp/input.json"
check_golden "$BLUEPRINT_WRITER" blueprint-expected.lean --from=json --standalone "$tmp/input.json"
