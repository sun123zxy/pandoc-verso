#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"

passed=0
failed=0

while IFS= read -r script; do
  rel="${script#./}"
  dir="$(dirname "$rel")"
  if out=$(cd "$dir" && bash test.sh 2>&1); then
    echo "PASS $dir"
    passed=$((passed + 1))
  else
    echo "FAIL $dir" >&2
    [ -n "$out" ] && echo "$out" >&2
    failed=$((failed + 1))
  fi
done < <(find . -mindepth 2 -name test.sh | sort)

if [ "$failed" -gt 0 ]; then
  echo "$failed/$((passed + failed)) tests failed." >&2
  exit 1
fi
echo "All $passed tests passed."
