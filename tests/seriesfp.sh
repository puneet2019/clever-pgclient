#!/usr/bin/env bash
# the server's error of a pipeline statement, then the end of the connection (with a FATAL or without) before or
# after its ReadyForQuery; a later statement ran and is kept. Which call says so? HIDDEN and EMPTY must be 0. tests/seriesfp.sh BINARY, inside tests/pg.sh.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bin=$1
dir=$(dirname "$0")
out=$(dirname "$bin")
bad=0
fi=$((PGPORT + 300))
perl "$dir/seriesfp/fi.pl" $fi "$PGPORT" > /dev/null 2>&1 &
c=$!
"$dir/waitport.sh" $fi $c || exit 1
tmo ${FP_LIMIT:-300} "$bin" $fi > "$out/seriesfp.log" 2>&1 < /dev/null || bad=1
echo "   $(grep -a '^fp:' "$out/seriesfp.log" | sed 's/^fp:/seriesfp:/' | cut -c1-200)"
grep -a '^HIDDEN\|^EMPTY' "$out/seriesfp.log" | head -6 | cut -c1-500 | sed 's/^/   /'
grep -aq '^fp: [0-9]* cases, HIDDEN 0, EMPTY 0' "$out/seriesfp.log" || bad=1
kill $c 2> /dev/null
[[ $bad == 0 ]] || exit 1
