#!/usr/bin/env bash
# the BEGIN of begin() fails (the proxy tests/seriesdc/px.pl changes its text) in front of a batch, a pipeline, a script or a single call; the
# failure is seen; then an INSERT and commit(): the block stays failed on our side, nothing may be kept, commit() is false. This is the program that uses the connection AFTER a failed BEGIN (defects planted in a build survive every suite that does not). tests/seriesbf.sh BINARY, inside tests/pg.sh.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bin=$1
dir=$(dirname "$0")
out=$(dirname "$bin")
bad=0
perl "$dir/seriesdc/px.pl" 6394 "$PGPORT" > /dev/null 2>&1 &
c=$!
"$dir/waitport.sh" 6394 $c || exit 1
tmo 50 "$bin" 6394 > "$out/seriesbf.log" 2>&1 < /dev/null || bad=1
echo "   $(grep -a '^bf:' "$out/seriesbf.log" | sed 's/^bf:/seriesbf:/' | cut -c1-200)"
grep -a '^WRONG' "$out/seriesbf.log" | head -6 | cut -c1-300 | sed 's/^/   /'
grep -aq '^bf: 12 cases, 0 wrong' "$out/seriesbf.log" || bad=1
"$dir/gone.sh" "$c" || { echo "   WRONG: the proxy is still there"; bad=1; }
[[ $bad == 0 ]] || exit 1
