#!/usr/bin/env bash
# tests/pool/chaos.sh PROGRAM WORLDS OUT (inside tests/pg.sh, from tests/pool.sh chaos): 24 tasks that misbehave over 1 to 5 connections, suspended
# and blocking, first in peace, then while a server process is killed with SIGKILL again and again, which makes PostgreSQL end every session and
# start anew. The program judges each world; here: that there were crashes, and that no session is left.
set -uo pipefail
prog=$1 worlds=$2 out=$3
bad=0
left() {
  local n=x
  for _ in $(seq 200); do
    n=$(psql -X -At -h 127.0.0.1 -p "$PGPORT" -U postgres -c "SELECT count(*) FROM pg_stat_activity WHERE application_name = 'chaos'" 2> /dev/null)
    [[ $n == 0 ]] && break
    sleep 0.1
  done
  [[ $n == 0 ]] || { echo "   WRONG: pool chaos: sessions left: $n"; bad=1; }
}
for hold in 0 1; do
  w=$([[ $hold == 1 ]] && echo blocking || echo suspended)
  for kill in 0 1; do
    k=
    crashes=0
    if [[ $kill == 1 ]]; then
      crashes=$(grep -c 'terminated by signal 9' "$PGLOG")
      (while :; do sleep 0.7; p=$(pgrep -o -f 'postgres: postgres shop 127'); [[ -n $p ]] && kill -9 "$p"; done) 2> /dev/null &
      k=$!
    fi
    "$prog" "$PGPORT" "$hold" "$worlds" 24 700 > "$out/chaos-$hold$kill.log" 2>&1 || { cat "$out/chaos-$hold$kill.log"; bad=1; }
    if [[ -n $k ]]; then
      kill "$k"
      wait "$k" 2> /dev/null
      crashes=$(($(grep -c 'terminated by signal 9' "$PGLOG") - crashes))
      [[ $crashes -gt 0 ]] || { echo "   WRONG: pool chaos: the server did not crash"; bad=1; }
    fi
    left
    ok=$(grep -c '^ok ' "$out/chaos-$hold$kill.log")
    if [[ $ok == "$worlds" ]]; then v=ok; else v=WRONG; bad=1; fi
    echo "pool chaos $w, $([[ $kill == 1 ]] && echo "$crashes crashes of the server" || echo "in peace"): $ok of $worlds worlds, $(awk '{ s += $4 } /^ok|^WRONG/ { } END { print s }' "$out/chaos-$hold$kill.log") uses: $v"
  done
done
exit $bad
