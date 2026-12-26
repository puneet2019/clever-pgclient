#!/usr/bin/env bash
# What a refused call uses up (tests/seriesuse): timeoutOnce() and uncached() are used up by the next call that starts something, whatever comes of it. 11 starting calls x the reasons of refusal x
# the two settings. tests/seriesuse.sh BINARY, inside tests/pg.sh.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bin=$1
out=$(dirname "$bin")
tmo 250 "$bin" > "$out/seriesuse.log" 2>&1 < /dev/null
s=$?
tail -1 "$out/seriesuse.log" | sed 's/^/   /'
grep -a '^WRONG' "$out/seriesuse.log" | head -8 | cut -c1-300
echo "   seriesuse: exit $s"
exit $s
