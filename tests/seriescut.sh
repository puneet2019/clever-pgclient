#!/usr/bin/env bash
# tests/seriescut: a result cut in the middle of its rows (the connection cut after K bytes to the client by tests/kill/cut.pl, and the time
# limit striking while rows arrive slowly), and a session killed at the Sync. Every kind (batch, pipeline, script), cache on and off, results of 200 rows of 1 KB and of 3,000 small
# rows: whenever endResult(), the end of nextResult() or finish() says well, the rows and sums are complete. tests/seriescut.sh BINARY, inside tests/pg.sh.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bad=0
gone() { "$(dirname "$0")/gone.sh" "$@" || { echo "   WRONG: a process of this suite is still there after it was stopped: $*"; bad=1; }; }
bin=$1
dir=$(dirname "$0")
out=$(dirname "$bin")
perl "$dir/kill/cut.pl" 6186 "$PGPORT" > /dev/null 2>&1 &
cutter=$!
"$dir/waitport.sh" 6186 $cutter || exit 1
tmo 280 "$bin" cut 6186 > "$out/seriescut.cut.log" 2>&1
s1=$?
gone "$cutter"
# the same through a socket that looks like a real network (segment size 536, buffers of 4096: the client's sends block)
CUT_SMALL=1 perl "$dir/kill/cut.pl" 6188 "$PGPORT" > /dev/null 2>&1 &
cutter=$!
"$dir/waitport.sh" 6188 $cutter || exit 1
tmo 280 "$bin" cut 6188 > "$out/seriescut.cutsmall.log" 2>&1
s4=$?
gone "$cutter"
tmo 250 "$bin" slow > "$out/seriescut.slow.log" 2>&1
s2=$?
tmo 60 "$bin" kill > "$out/seriescut.kill.log" 2>&1
s3=$?
(cat "$out"/seriescut.cut.log; sed 's/^seriescut cut/seriescut smallcut/' "$out"/seriescut.cutsmall.log; cat "$out"/seriescut.slow.log "$out"/seriescut.kill.log) | grep -a '^seriescut' | sed 's/^/   /'
grep -a '^SHORT\|^SILENT\|^FIN\|^no login' "$out"/seriescut.*.log | head -6 | cut -c1-300
echo "   seriescut: exits $s1 $s4 $s2 $s3"
[[ $bad == 0 && $s1 == 0 && $s4 == 0 && $s2 == 0 && $s3 == 0 ]] || exit 1
