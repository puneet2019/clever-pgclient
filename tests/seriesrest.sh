#!/usr/bin/env bash
# A series with a rest waiting (tests/seriesrest): the send of a series never waits; what the kernel does not take stays in `out` and goes out from the calls that read. The connection goes through
# tests/kill/cut.pl on a socket that looks like a real network (CUT_SMALL=1), the server is busy with pg_sleep(1.2) and then has to read a parameter of 20 MB. Cases: the time limit, the session killed,
# skip(), finish(), rollback() and the end of transaction(), each while the rest waits, for a batch and a pipeline. tests/seriesrest.sh BINARY, inside tests/pg.sh.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bad=0
bin=$1
dir=$(dirname "$0")
out=$(dirname "$bin")
gone() { "$dir/gone.sh" "$@" || { echo "   WRONG: a process of this suite is still there after it was stopped: $*"; bad=1; }; }
CUT_SMALL=1 perl "$dir/kill/cut.pl" 6192 "$PGPORT" > /dev/null 2>&1 &
cutter=$!
"$dir/waitport.sh" 6192 $cutter || exit 1
for c in limit kill skip finish rollback endtx; do
  tmo 100 "$bin" 6192 $c > "$out/seriesrest.$c.log" 2>&1 < /dev/null
  rc=$?
  grep -a '^seriesrest' "$out/seriesrest.$c.log" | cut -c1-260 | sed 's/^/   /'
  [[ $rc == 0 ]] || { echo "   WRONG: seriesrest $c: exit $rc"; bad=1; }
done
gone "$cutter"
[[ $bad == 0 ]] || exit 1
