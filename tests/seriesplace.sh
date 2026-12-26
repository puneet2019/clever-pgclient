#!/usr/bin/env bash
# tests/seriesplace: the connection is cut after K bytes to the client in a pipeline of 200 with every 7th failing, a pipeline of 200, batches of 2
# and of 150, a pipeline [1/0, INSERT, INSERT] and a batch [INSERT, 1/0]. EFFECT: a row that is there whose result was not reported as good and no failure says mayHaveRun. PLACE: the
# loss is not at the first statement without an answer. FIN: finish() true though the connection was lost before the end was read, or a result told good was not kept.
# tests/seriesplace.sh BINARY, inside tests/pg.sh.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bad=0
gone() { "$(dirname "$0")/gone.sh" "$@" || { echo "   WRONG: a process of this suite is still there after it was stopped: $*"; bad=1; }; }
bin=$1
dir=$(dirname "$0")
out=$(dirname "$bin")
perl "$dir/kill/cut.pl" 6187 "$PGPORT" > /dev/null 2>&1 &
cutter=$!
"$dir/waitport.sh" 6187 $cutter || exit 1
tmo 500 "$bin" 6187 > "$out/seriesplace.log" 2>&1 < /dev/null
s=$?
gone "$cutter"
# the same through a socket that looks like a real network (segment size 536, buffers of 4096)
CUT_SMALL=1 perl "$dir/kill/cut.pl" 6189 "$PGPORT" > /dev/null 2>&1 &
cutter=$!
"$dir/waitport.sh" 6189 $cutter || exit 1
tmo 500 "$bin" 6189 > "$out/seriesplace.small.log" 2>&1 < /dev/null
s2=$?
gone "$cutter"
[[ $s2 == 0 ]] || s=1
grep -a '^seriesplace' "$out/seriesplace.log" | sed 's/^/   /'
grep -a '^seriesplace' "$out/seriesplace.small.log" | sed 's/^seriesplace/seriesplace small/; s/^/   /'
grep -a '^EFFECT\|^PLACE\|^FIN\|^no login\|^setup' "$out/seriesplace.log" | head -6 | cut -c1-300
echo "   seriesplace: exit $s"
[[ $bad == 0 ]] || s=1
exit $s
