#!/usr/bin/env bash
# tests/seriesst: a start that is refused or fails after a good series (the session killed while idle, a zero byte, no statements, begin() and a script whose
# BEGIN meets the dead session): finish() and nextResult() do not speak for the series before; Q ROLLBACK TO in a script in transaction(), behind strings and comments, with the README's outcome (the safe
# side: the block ended the transaction); C chains as text; F COMMIT PREPARED and
# ROLLBACK PREPARED behind comments; S single calls after a series that was led out. tests/seriesst.sh BINARY, inside tests/pg.sh.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bin=$1
out=$(dirname "$bin")
tmo 250 "$bin" > "$out/seriesst.log" 2>&1 < /dev/null
s=$?
tail -1 "$out/seriesst.log" | sed 's/^/   /'
grep -a '^WRONG\|^setup' "$out/seriesst.log" | head -8 | cut -c1-360
echo "   seriesst: exit $s"
exit $s
