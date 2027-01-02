#!/usr/bin/env bash
# Composites in typed rows of COPY against PostgreSQL (tests/copycomp): tests/copycomp.sh BINARY, inside tests/pg.sh. COPYCOMP_PARTS: the parts to run (all). POOLED=0: not through PgBouncer, POOLED=2: only through it.
# Exits 1 on a wrong case.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
source "$here/limit.sh"
PGOPTIONS="-c client_min_messages=warning" psql -X -q -At -v ON_ERROR_STOP=1 -h 127.0.0.1 -p "$PGPORT" -U postgres -f "$here/copycomp/types.sql" || exit 1
red=0
D=$(mktemp -d)
tap=
real=$PGPORT
trap '[[ -z $tap ]] || pkill -9 -f "copycomp/tap.pl" 2> /dev/null; [[ ! -f $D/pb.pid ]] || kill -9 "$(cat "$D/pb.pid")" 2> /dev/null; rm -rf "$D"' EXIT
# wire NAME PORT: the messages of each COPY, through tests/copycomp/tap.pl in front of PORT, against tests/copycomp/wire.expect
wire() {
  perl "$here/copycomp/tap.pl" $((real + 1100)) "$2" "$D/$1" &
  tap=$!
  "$here/waitport.sh" $((real + 1100)) $tap || return 1
  local s=0
  COPYCOMP_REAL=$real PGPORT=$((real + 1100)) tmo 100 "$3" wire || s=1
  pkill -9 -f copycomp/tap.pl; wait "$tap" 2> /dev/null; tap=
  sed "s/^/$1 /" "$D/$1" > "$D/seen"
  grep "^$1 " "$here/copycomp/wire.expect" | diff - "$D/seen" > "$D/diff" || { echo "WRONG wire: the messages (<: due, >: seen)"; cat "$D/diff"; s=1; }
  echo "copycomp: $1 wire: $(grep -c . "$D/seen") flights"
  return $s
}
# lost NAME PORT: what pool.use() says when the session ends behind the refusal of a check, before its ReadyForQuery
lost() {
  local s=0 how
  for how in fatal gone crash; do
    perl "$here/copycomp/tap.pl" $((real + 1100)) "$2" "$D/none" "$how" &
    tap=$!
    "$here/waitport.sh" $((real + 1100)) $tap || return 1
    COPYCOMP_REAL=$real PGPORT=$((real + 1100)) tmo 100 "$3" lost "$how" "$1" || s=1
    pkill -9 -f copycomp/tap.pl; wait "$tap" 2> /dev/null; tap=
  done
  return $s
}
if [[ ${POOLED:-1} != 2 ]]; then
  for part in ${COPYCOMP_PARTS:-values words limit changes view pool blind wire lost}; do
    if [[ $part == wire || $part == lost ]]; then "$part" direct "$PGPORT" "$1" || red=1; else tmo 200 "$1" "$part" || red=1; fi
  done
fi
[[ ${POOLED:-1} != 0 ]] || exit $red
# through PgBouncer in transaction mode; the other session works at the server itself
printf '"postgres" ""\n"poor" ""\n' > "$D/users"
{
  echo "[databases]"; echo "postgres = host=127.0.0.1 port=$PGPORT"
  echo "[pgbouncer]"; echo "listen_addr = 127.0.0.1"; echo "listen_port = $((PGPORT + 1000))"; echo "unix_socket_dir ="
  echo "auth_type = trust"; echo "auth_file = $D/users"; echo "pool_mode = transaction"; echo "default_pool_size = 2"; echo "max_prepared_statements = 100"
  echo "logfile = $D/pb.log"; echo "pidfile = $D/pb.pid"
} > "$D/pb.ini"
"${PGBOUNCER:-pgbouncer}" -q -d "$D/pb.ini" > /dev/null 2>&1
for _ in $(seq 100); do pg_isready -q -h 127.0.0.1 -p $((PGPORT + 1000)) && break; sleep 0.1; done
for part in ${COPYCOMP_PARTS:-values words limit changes view blind wire lost}; do
  if [[ $part == wire || $part == lost ]]; then "$part" pooled $((real + 1000)) "$1" || red=1; else
    COPYCOMP_REAL=$real PGPORT=$((real + 1000)) tmo 200 "$1" "$part" | sed 's/^copycomp: /copycomp: pooled /'
    [[ ${PIPESTATUS[0]} == 0 ]] || red=1
  fi
done
exit $red
