#!/usr/bin/env bash
# the last points of the after err() and rollback() true the connection takes the next call (a seen failure goes back over what the end of the series landed when the connection is alive), in a block and
# outside one, with one failing statement and with two. tests/seriesrb.sh BINARY, inside tests/pg.sh.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bin=$1
out=$(dirname "$bin")
bad=0
tmo 60 "$bin" > "$out/seriesrb.log" 2>&1 < /dev/null || bad=1
echo "   $(grep -a '^rb:' "$out/seriesrb.log" | sed 's/^rb:/seriesrb:/' | cut -c1-200)"
grep -a '^WRONG' "$out/seriesrb.log" | head -6 | cut -c1-400 | sed 's/^/   /'
grep -aq '^rb: 14 cases, 0 wrong' "$out/seriesrb.log" || bad=1
[[ $bad == 0 ]] || exit 1
