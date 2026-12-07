#!/usr/bin/env bash
set -euo pipefail
source "${COMMON_SH:-$(cd "$(dirname "$0")" && pwd)/../../common.sh}"

check_golden "$VERSO_WRITER" expected.lean --from=markdown --standalone < input.md
