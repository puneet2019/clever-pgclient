#!/usr/bin/env bash
# Ninth round: what a series still owes (its late error) is said by every call that starts something and speaks for the whole series, the reason of a getter is kept, and dropping a result does not wait for the next statement.
# tests/seriesnine.sh BINARY, inside tests/pg.sh.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bin=$1
dir=$(dirname "$0")
out=$(dirname "$bin")
bad=0
perl "$dir/seriesnine/dr.pl" 6398 "$PGPORT" > /dev/null 2>&1 &
d=$!
perl "$dir/seriesdc/px.pl" 6399 "$PGPORT" > /dev/null 2>&1 &
c=$!
"$dir/waitport.sh" 6398 "$d" || exit 1
"$dir/waitport.sh" 6399 "$c" || exit 1
tmo 60 "$bin" 6398 6399 > "$out/seriesnine.log" 2>&1 < /dev/null || bad=1
echo "   $(grep -a '^nine:' "$out/seriesnine.log" | sed 's/^nine:/seriesnine:/' | cut -c1-200)"
grep -a '^WRONG' "$out/seriesnine.log" | head -6 | cut -c1-400 | sed 's/^/   /'
grep -aq '^nine: 30 cases, 0 wrong' "$out/seriesnine.log" || bad=1
"$dir/gone.sh" "$c" "$d" || { echo "   WRONG: a proxy is still there"; bad=1; }
[[ $bad == 0 ]] || exit 1
