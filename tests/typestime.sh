#!/usr/bin/env bash
# date, timestamp and timestamptz as values (tests/typestime): tests/typestime.sh BINARY [RELEASE-BINARY], inside tests/pg.sh. `real` runs against the PostgreSQL 17 server (the oracle
# both ways, for the numbers), `days` needs no server: every day of the window of the years -4800 to 10000 (TYPESTIME_FULL=1: every day of the server's range, in
# four parts side by side, by the release binary). Exits 1 if any check fails.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bin=$1
daysbin=${2:-$1}
log=$(dirname "$bin")
bad=0
tmo 600 "$bin" real "${PGPORT:-5432}" > "$log/typestime.real.log" 2>&1 || bad=1
grep -v '^ok' "$log/typestime.real.log" | head -20
echo "   $(tail -1 "$log/typestime.real.log")"
full=""
[[ ${TYPESTIME_FULL:-0} == 1 ]] && full=FULL
port=${TYPESTIME_PORT:-6495}
perl "$(dirname "$0")/typesarr/srv.pl" "$port" &
srv=$!
"$(dirname "$0")/waitport.sh" "$port" $srv || exit 1
tmo 100 "$bin" bad "$port" > "$log/typestime.bad.log" 2>&1 || bad=1
grep -v '^ok' "$log/typestime.bad.log" | head -20
echo "   $(tail -1 "$log/typestime.bad.log")"
"$(dirname "$0")/gone.sh" "$srv" || { echo "   WRONG: the scripted server is still there"; bad=1; }
if [[ $full == "" ]]; then
  tmo 400 "$bin" days > "$log/typestime.days.log" 2>&1 || bad=1
  grep -v '^ok' "$log/typestime.days.log" | head -20
  echo "   $(tail -1 "$log/typestime.days.log")"
else
  # every day of the server's range, 2,147,483,494 of them, in four parts side by side (one process of a dev build took over 20 minutes on a slow machine)
  rm -f "$log"/typestime.days.[0-9].log
  pids=()
  for part in 0 1 2 3; do
    tmo 1200 "$daysbin" days FULL $part 4 > "$log/typestime.days.$part.log" 2>&1 &
    pids+=($!)
  done
  good=1
  for p in "${pids[@]}"; do wait "$p" || good=0; done
  cat "$log"/typestime.days.[0-9].log | grep -v '^ok\|^typestime: 1 checks, 0 wrong$' | head -20
  # three parts look at one day of the part before them once more
  seen=$(cat "$log"/typestime.days.[0-9].log | sed -n 's/^ok .*: \([0-9]*\) days (.*), 0 wrong, first $/\1/p' | awk '{ s += $1 } END { printf "%d", s }')
  [[ $seen == 2147483497 ]] || { echo "   WRONG: typestime days: $seen days seen in the four parts, 2147483497 are due"; good=0; }
  if [[ $good == 1 ]]; then echo "   typestime: 1 checks, 0 wrong"; else echo "   typestime: 1 checks, 1 wrong"; bad=1; fi
fi
exit $bad
