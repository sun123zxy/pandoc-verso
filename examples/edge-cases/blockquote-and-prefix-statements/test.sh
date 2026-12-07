#!/usr/bin/env bash
set -euo pipefail
source "${COMMON_SH:-$(cd "$(dirname "$0")" && pwd)/../../common.sh}"

check_golden "$BLUEPRINT_WRITER" blueprint-expected.verso --from=markdown input.md
