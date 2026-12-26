#!/usr/bin/env bash
# tests/seriesfr: a healthy connection and a series [SELECT 1, SELECT N rows, SELECT 1], N = 1 to 60,000, with one or two columns, in a batch, a
# pipeline and a script, led out six ways (finish() at once or after a result or inside the big one, skip() and endResult() on each result, rollback()): no call waits for bytes that the
# server has no reason to send (the time limit of 700 ms is not touched), and the connection works afterwards. tests/seriesfr.sh BINARY, inside tests/pg.sh.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bin=$1
out=$(dirname "$bin")
tmo 300 "$bin" > "$out/seriesfr.log" 2>&1 < /dev/null
s=$?
# and through tests/kill/cut.pl, which only forwards here, with a listening socket that looks like a real network (segment size 536, buffers of 4096)
dir=$(dirname "$0")
CUT_SMALL=1 perl "$dir/kill/cut.pl" 6190 "$PGPORT" > /dev/null 2>&1 &
cutter=$!
"$dir/waitport.sh" 6190 $cutter || exit 1
tmo 400 "$bin" 6190 > "$out/seriesfr.small.log" 2>&1 < /dev/null
s2=$?
"$dir/gone.sh" "$cutter" || { echo "   WRONG: the cutter is still there"; s=1; }
[[ $s2 == 0 ]] || s=1
tail -1 "$out/seriesfr.small.log" | sed 's/^seriesfr:/seriesfr small socket:/; s/^/   /'
tail -1 "$out/seriesfr.log" | sed 's/^/   /'
grep -a '^WRONG' "$out/seriesfr.log" | head -6 | cut -c1-300
echo "   seriesfr: exit $s"
exit $s
