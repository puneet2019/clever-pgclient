#!/usr/bin/env bash
# tests/seriesct: the connection is cut after K bytes to the client (tests/kill/cut.pl), a series inside begin() and
# transaction(), and one outside: no row that was not reported and not said by mayHaveRun, and err().query is the place of the first statement without an
# answer. tests/seriesct.sh BINARY, inside tests/pg.sh.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bad=0
gone() { "$(dirname "$0")/gone.sh" "$@" || { echo "   WRONG: a process of this suite is still there after it was stopped: $*"; bad=1; }; }
bin=$1
dir=$(dirname "$0")
out=$(dirname "$bin")
perl "$dir/kill/cut.pl" 6183 "$PGPORT" > /dev/null 2>&1 &
cutter=$!
"$dir/waitport.sh" 6183 $cutter || exit 1
tmo 500 "$bin" 6183 150 > "$out/seriesct.log" 2>&1
s=$?
gone "$cutter"
grep -a '^kind' "$out/seriesct.log" | sed 's/^/   seriesct /'
grep -a '^WRONG\|^PLACE' "$out/seriesct.log" | head -6 | cut -c1-300
echo "   seriesct: exit $s"
[[ $bad == 0 ]] || s=1
exit $s
