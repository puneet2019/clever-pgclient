#!/usr/bin/env bash
# A loop over next() that ended too early is never followed by ok() true (tests/loopend): tests/loopend.sh BINARY, inside tests/pg.sh. CUT_PORT (6156) is the port of the proxy that cuts a connection. Exits 1 on a wrong case.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
here=$(dirname "$0")
export CPG_CUTPORT=${CUT_PORT:-6156}
perl "$here/kill/cut.pl" "$CPG_CUTPORT" "$PGPORT" &
cutter=$!
trap 'kill -9 $cutter 2> /dev/null' EXIT
"$here/waitport.sh" "$CPG_CUTPORT" $cutter || exit 1
tmo 400 "$1"
s=$?
"$here/gone.sh" "$cutter" || { echo "WRONG: loopend: the proxy is still there"; s=1; }
exit $s
