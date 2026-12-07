#!/usr/bin/env bash
set -euo pipefail
source "${COMMON_SH:-$(cd "$(dirname "$0")" && pwd)/../../common.sh}"

check_golden "$VERSO_WRITER" expected.verso --from=markdown input.md
check_golden "$BLUEPRINT_WRITER" blueprint-expected.verso --from=markdown input.md
