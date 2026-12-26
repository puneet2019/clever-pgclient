#!/usr/bin/env bash
# Which series nextResult(), endResult() and finish() speak for (tests/seriesclaim): Busy keeps the open series; a refused or failed start leaves a series that did not start (its own failure, every time); any
# other starting call ends the claim of the last series (State, mayHaveRun as it stood); finish() twice stays true. tests/seriesclaim.sh BINARY, inside tests/pg.sh.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bin=$1
out=$(dirname "$bin")
tmo 250 "$bin" > "$out/seriesclaim.log" 2>&1 < /dev/null
s=$?
tail -1 "$out/seriesclaim.log" | sed 's/^/   /'
grep -a '^WRONG\|^setup' "$out/seriesclaim.log" | head -10 | cut -c1-360
echo "   seriesclaim: exit $s"
exit $s
