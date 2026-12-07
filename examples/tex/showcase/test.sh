#!/usr/bin/env bash
set -euo pipefail
source "${COMMON_SH:-$(cd "$(dirname "$0")" && pwd)/../../common.sh}"

check_golden "$VERSO_WRITER" expected.lean --from=latex --standalone input.tex
check_golden "$BLUEPRINT_WRITER" blueprint-expected.lean --from=latex --standalone input.tex
