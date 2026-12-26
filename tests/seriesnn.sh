#!/usr/bin/env bash
# 336 cases for the rule that a FATAL is folded for the series, and transaction() with a batch or a pipeline [ROLLBACK, CALL p()], p
# inserts, commits, and its session is then ended (FATAL); the same with a DO block; with that rule gone 12 cases say State with mayHaveRun false and 1 row kept. A line tagged HIDDEN is a failure.
# tests/seriesnn.sh BINARY, inside tests/pg.sh.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bin=$1
out=$(dirname "$bin")
bad=0
tmo 170 "$bin" > "$out/seriesnn.log" 2>&1 < /dev/null || bad=1
h=$(grep -ac '^HIDDEN' "$out/seriesnn.log")
echo "   seriesnn: $(grep -ac '^k \|^HIDDEN' "$out/seriesnn.log") cases, HIDDEN $h"
grep -a '^HIDDEN' "$out/seriesnn.log" | head -5 | cut -c1-250 | sed 's/^/   /'
[[ $h == 0 ]] || bad=1
[[ $bad == 0 ]] || exit 1
