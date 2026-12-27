#!/usr/bin/env bash
# time and interval as values (tests/typesti): tests/typesti.sh BINARY, inside tests/pg.sh. `real` runs against the PostgreSQL 17 server (the oracle both ways, in a session in
# New York, in each IntervalStyle), `bad` against the scripted server tests/typesarr/srv.pl (widths, the edges of the range, other types). Exits 1 if any check fails.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bin=$1
log=$(dirname "$bin")
bad=0
tmo 500 "$bin" real "${PGPORT:-5432}" > "$log/typesti.real.log" 2>&1 || bad=1
grep -v '^ok' "$log/typesti.real.log" | head -20
echo "   $(tail -1 "$log/typesti.real.log")"
port=${TYPESTI_PORT:-6497}
perl "$(dirname "$0")/typesarr/srv.pl" "$port" &
srv=$!
"$(dirname "$0")/waitport.sh" "$port" $srv || exit 1
tmo 200 "$bin" bad "$port" > "$log/typesti.bad.log" 2>&1 || bad=1
grep -v '^ok' "$log/typesti.bad.log" | head -20
echo "   $(tail -1 "$log/typesti.bad.log")"
"$(dirname "$0")/gone.sh" "$srv" || { echo "   WRONG: the scripted server is still there"; bad=1; }
exit $bad
