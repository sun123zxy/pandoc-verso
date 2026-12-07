#!/usr/bin/env bash
# Shared test helpers for per-case examples/**/test.sh scripts.

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSO_WRITER="$ROOT/filters/verso.lua"
BLUEPRINT_WRITER="$ROOT/filters/verso-blueprint.lua"

if command -v pandoc >/dev/null 2>&1; then
  PANDOC=(pandoc)
elif command -v quarto >/dev/null 2>&1; then
  PANDOC=(quarto pandoc)
else
  echo "Neither 'pandoc' nor 'quarto' found in PATH" >&2
  exit 1
fi

check_golden() {
  local writer="$1" expected="$2"
  shift 2
  local actual
  actual="$(mktemp)"
  trap 'rm -f "$actual"' RETURN
  "${PANDOC[@]}" "--to=$writer" "$@" > "$actual"
  diff -u "$expected" "$actual"
}

check_err() {
  local writer="$1" expected_file="$2"
  shift 2
  local expected err_out rc=0
  expected="$(cat "$expected_file")"
  err_out="$("${PANDOC[@]}" "--to=$writer" "$@" 2>&1 >/dev/null)" || rc=$?
  if [ "$rc" -eq 0 ]; then
    echo "expected failure containing: $expected" >&2
    return 1
  fi
  if [[ "$err_out" != *"$expected"* ]]; then
    echo "expected stderr containing: $expected" >&2
    echo "got:" >&2
    echo "$err_out" >&2
    return 1
  fi
}
