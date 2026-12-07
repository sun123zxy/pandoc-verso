#!/usr/bin/env bash
set -euo pipefail
source "${COMMON_SH:-$(cd "$(dirname "$0")" && pwd)/../../common.sh}"

check_err "$BLUEPRINT_WRITER" blueprint-expected.err --from=markdown input.md
