#!/usr/bin/env bash
# How a series ends (tests/seriesend), one case each against the real server: rollback() and the end of transaction() end an open series (State, every time, mayHaveRun by what
# may have run); finish() refuses an unseen failure and keeps it; finish() gives the first failure of two; timeoutOnce() before a series holds for it only.
# tests/seriesend.sh BINARY, inside tests/pg.sh.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bin=$1
out=$(dirname "$bin")
tmo 120 "$bin" > "$out/seriesend.log" 2>&1 < /dev/null
s=$?
tail -1 "$out/seriesend.log" | sed 's/^/   /'
grep -a '^WRONG\|^setup' "$out/seriesend.log" | head -8 | cut -c1-360
echo "   seriesend: exit $s"
exit $s
