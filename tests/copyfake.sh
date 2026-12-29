#!/usr/bin/env bash
# COPY FROM against a scripted server (tests/copyfake/srv.pl), which also judges the client: tests/copyfake.sh BINARY. FAKE_PORT (6133) is its port. Exits 1 on a wrong case.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
here=$(dirname "$0")
D=$(mktemp -d)
export CPG_FAKE=${FAKE_PORT:-6133}
perl "$here/copyfake/srv.pl" "$CPG_FAKE" "$D" &
srv=$!
trap 'kill -9 $srv 2> /dev/null; rm -rf "$D"' EXIT
"$here/waitport.sh" "$CPG_FAKE" $srv || exit 1
tmo 300 "$1"
s=$?
"$here/gone.sh" "$srv" || { echo "WRONG: copyfake: the server is still there"; s=1; }
exit $s
