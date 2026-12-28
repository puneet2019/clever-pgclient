#!/usr/bin/env bash
# The suspended calls of one connection (tests/susp/main.clvr), inside tests/pg.sh: tests/susp.sh BINARY VIAC-BINARY HOLD-BINARY. The same program, built by default and with --via-c (the runtime of the C route cannot join a
# wait for a socket with a wait for a time, so each wait must come back every 5 ms: without that a call takes its whole time limit there). Two helpers stand beside the server (their ports are PGPORT + 200 and
# + 300, as the other suites' proxies are): tests/susp/slow.pl, a proxy to the server that stops reading for 2.5 s once and closes the connection of a cancel late, and tests/susp/six.pl, a server on ::1 only (where the
# container has no ::1 the checks that need it say NOT TESTED, and are no ok). A third binary, tests/hold, runs beside tests/susp/hold.pl (PGPORT + 201 and + 301) with one thread (CLEVER_THREADS=1): the last receive of the cancel of another task, ordered by events. Exits 1 if a check fails.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
log=$(dirname "$1")
bad=0
slow=$((${PGPORT:-5432} + 200))
six=$((${PGPORT:-5432} + 300))
perl "$(dirname "$0")/susp/slow.pl" "$slow" "${PGPORT:-5432}" &
spid=$!
"$(dirname "$0")/waitport.sh" "$slow" $spid || exit 1
perl "$(dirname "$0")/susp/six.pl" "$six" > "$log/six.log" 2>&1 &
xpid=$!
# the listener on ::1 holds its port, or it is gone (a container without ::1): waited for, not guessed
"$(dirname "$0")/waitport.sh" "$six" $xpid > /dev/null 2>&1 || six=0
export SLOWPORT=$slow SIXPORT=$six
for pair in "default:$1" "via-c:$2"; do
  label=${pair%%:*}
  bin=${pair#*:}
  tmo 300 "$bin" > "$log/susp.$label.log" 2>&1 || bad=1
  grep -v '^ok' "$log/susp.$label.log"
  echo "   susp ($label): $(tail -1 "$log/susp.$label.log")"
done
holdp=$((${PGPORT:-5432} + 201))
ctlp=$((${PGPORT:-5432} + 301))
perl "$(dirname "$0")/susp/hold.pl" "$holdp" "${PGPORT:-5432}" "$ctlp" &
hpid=$!
"$(dirname "$0")/waitport.sh" "$holdp" $hpid || exit 1
HOLDPORT=$holdp CTLPORT=$ctlp CLEVER_THREADS=1 tmo 120 "$3" > "$log/susp.hold.log" 2>&1 || bad=1
grep -v "^ok" "$log/susp.hold.log"
echo "   susp (hold): $(tail -1 "$log/susp.hold.log")"
"$(dirname "$0")/gone.sh" $spid $xpid $hpid || { echo "   WRONG: a helper of this suite is still there after it was stopped"; bad=1; }
exit $bad
