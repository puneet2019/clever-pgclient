#!/usr/bin/env bash
# two calls after a phase of a series, then close(). Phases 5 and 6 are the large piece that waits while the connection ends, an
# answer of the pipeline already read with err() and then ANY starting call. Every line HIDDEN, BAD and UNUSABLE must be 0. tests/seriesd2.sh BINARY FROM TO, inside tests/pg.sh.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bin=$1; from=$2; to=$3
dir=$(dirname "$0")
out=$(dirname "$bin")
bad=0
px=$((PGPORT + 300))
perl "$dir/seriesdc/px.pl" $px "$PGPORT" > /dev/null 2>&1 &
c=$!
"$dir/waitport.sh" $px $c || exit 1
tmo ${D2_LIMIT:-900} "$bin" $px $from $to > "$out/seriesd2.log" 2>&1 < /dev/null || bad=1
grep -a '^d2 ph' "$out/seriesd2.log" | sed 's/^d2/   seriesd2/' | cut -c1-200
grep -a '^HIDDEN\|^BAD\|^UNUSABLE' "$out/seriesd2.log" | head -6 | cut -c1-500 | sed 's/^/   /'
grep -a '^d2 ph' "$out/seriesd2.log" | grep -avq 'HIDDEN 0 BAD 0 UNUSABLE 0' && bad=1
"$dir/gone.sh" "$c" || { echo "   WRONG: the proxy is still there"; bad=1; }
[[ $bad == 0 ]] || exit 1
