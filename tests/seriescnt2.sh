#!/usr/bin/env bash
# tests/seriescnt2: a pipeline [BEGIN nonsense, INSERT, INSERT] cut after each of the first 419 bytes to the server (c) and to the client (s): no row behind
# `mayHaveRun` false (HIDDEN), no success with a row missing (TRUE), and connections must have been lost. tests/seriescnt2.sh BINARY, inside tests/pg.sh.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bad=0
bin=$1
dir=$(dirname "$0")
out=$(dirname "$bin")
gone() { "$dir/gone.sh" "$@" || { echo "   WRONG: a process of this suite is still there after it was stopped: $*"; bad=1; }; }
perl "$dir/kill/cut.pl" 6194 "$PGPORT" > /dev/null 2>&1 &
cutter=$!
"$dir/waitport.sh" 6194 $cutter || exit 1
for m in c s; do
  tmo 200 "$bin" $m 6194 > "$out/seriescnt2.$m.log" 2>&1 < /dev/null || bad=1
  grep -a '^seriescnt2\|^HIDDEN\|^TRUE\|^WRONG' "$out/seriescnt2.$m.log" | head -4 | cut -c1-250 | sed 's/^/   /'
done
gone "$cutter"
exit $bad
