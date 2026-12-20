#!/usr/bin/env bash
set -euo pipefail

diff -u expected.verso <(pandoc --from=markdown --to=../../../filters/verso.lua input.md)

# Verify `--id-prefix` interacts consistently with encoded non-ASCII IDs and refs.
prefixed=$(pandoc --from=markdown --to=../../../filters/verso.lua --id-prefix=ch1: input.md)
grep -qF 'tag := "ch1_u003a_u5f15_u8a00"' <<<"$prefixed"
grep -qF 'file := "ch1_u003a_u5f15_u8a00"' <<<"$prefixed"
grep -qF '{ref "ch1_u003a_u9884_u5907"}[预备]' <<<"$prefixed"
grep -qF ':::div "ch1_u003a_u5f15_u8a00-_u6846"' <<<"$prefixed"
grep -qF '{ref "ch1_u003asec_u002ea"}[ASCII 碰撞节]' <<<"$prefixed"
