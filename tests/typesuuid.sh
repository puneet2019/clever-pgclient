#!/usr/bin/env bash
# The uuid as a value (tests/typesuuid): tests/typesuuid.sh BINARY, inside tests/pg.sh. `real` runs against the PostgreSQL 17 server (the oracle both ways),
# `bad` against the scripted server tests/typesuuid/srv.pl (widths 0 to 20 and NULL of a uuid column, 16 bytes of other types). Exits 1 if any check fails.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bin=$1
dir=$(dirname "$0")/typesuuid
log=$(dirname "$bin")
bad=0
gone() { "$(dirname "$0")/gone.sh" "$@" || { echo "   WRONG: a process of this suite is still there after it was stopped: $*"; bad=1; }; }
tmo 300 "$bin" real "${PGPORT:-5432}" > "$log/typesuuid.real.log" 2>&1 || bad=1
grep -v '^ok' "$log/typesuuid.real.log" | head -20
echo "   $(tail -1 "$log/typesuuid.real.log")"
port=${TYPESUUID_PORT:-6498}
perl "$dir/srv.pl" "$port" &
srv=$!
"$(dirname "$0")/waitport.sh" "$port" $srv || exit 1
tmo 100 "$bin" bad "$port" > "$log/typesuuid.bad.log" 2>&1 || bad=1
grep -v '^ok' "$log/typesuuid.bad.log" | head -20
echo "   $(tail -1 "$log/typesuuid.bad.log")"
gone "$srv"
exit $bad
