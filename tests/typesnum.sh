#!/usr/bin/env bash
# numeric as a value (tests/typesnum): tests/typesnum.sh BINARY, inside tests/pg.sh. `real` runs against the PostgreSQL 17 server (the oracle both ways), `bad` against the
# scripted server tests/typesarr/srv.pl (every malformed form: the getter and text() agree on each). Exits 1 if any check fails.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bin=$1
log=$(dirname "$bin")
bad=0
gone() { "$(dirname "$0")/gone.sh" "$@" || { echo "   WRONG: a process of this suite is still there after it was stopped: $*"; bad=1; }; }
tmo 300 "$bin" real "${PGPORT:-5432}" > "$log/typesnum.real.log" 2>&1 || bad=1
grep -v '^ok' "$log/typesnum.real.log" | head -20
echo "   $(tail -1 "$log/typesnum.real.log")"
port=${TYPESNUM_PORT:-6496}
perl "$(dirname "$0")/typesarr/srv.pl" "$port" &
srv=$!
"$(dirname "$0")/waitport.sh" "$port" $srv || exit 1
tmo 200 "$bin" bad "$port" > "$log/typesnum.bad.log" 2>&1 || bad=1
grep -v '^ok' "$log/typesnum.bad.log" | head -20
echo "   $(tail -1 "$log/typesnum.bad.log")"
gone "$srv"
exit $bad
