#!/usr/bin/env bash
# 100,000 statements in one batch on a heap of 8 MiB (tests/seriesmem): tests/seriesmem.sh BINARY, inside tests/pg.sh.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bin=$1
out=$(dirname "$bin")
tmo 300 "$bin" 100000 > "$out/seriesmem.run.log" 2>&1
s=$?
echo "   seriesmem: $(tail -1 "$out/seriesmem.run.log")"
grep -a '^WRONG' "$out/seriesmem.run.log" | head -3
h=0
for w in 0 1 2 3 4; do
  tmo 300 "$bin" held $w > "$out/seriesmem.held.$w.log" 2>&1
  hw=$?
  echo "   seriesmem held way $w: $(tail -1 "$out/seriesmem.held.$w.log")"
  grep -a '^WRONG' "$out/seriesmem.held.$w.log" | head -3
  [[ $hw == 0 ]] || h=1
done
[[ $s == 0 && $h == 0 ]]
