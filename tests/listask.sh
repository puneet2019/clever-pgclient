#!/usr/bin/env bash
# Lists whose types are asked for, against PostgreSQL (tests/listask): tests/listask.sh BINARY, inside tests/pg.sh. LISTASK_PARTS: the parts to run (all). POOLED: 0 without PgBouncer, 2 only the cases through it. Exits 1 on a wrong case.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
source "$here/limit.sh"
psql -X -q -v ON_ERROR_STOP=1 -h 127.0.0.1 -p "$PGPORT" -U postgres -f "$here/listask/tables.sql" || exit 1
red=0
parts=${LISTASK_PARTS:-fits back cases}
[[ ${POOLED:-1} != 2 ]] || parts=
for part in $parts; do
  for cache in 32 0; do
    LISTASK_CACHE=$cache tmo 200 "$1" "$part" || red=1
  done
done
[[ ${POOLED:-1} != 0 ]] || exit $red
# through PgBouncer in transaction mode: four clients on two connections of the server, so the next use of a statement is often on the other one
D=$(mktemp -d)
trap '[[ ! -f $D/pb.pid ]] || kill -9 "$(cat "$D/pb.pid")" 2> /dev/null; rm -rf "$D"' EXIT
printf '"postgres" ""\n' > "$D/users"
{
  echo "[databases]"; echo "postgres = host=127.0.0.1 port=$PGPORT"
  echo "[pgbouncer]"; echo "listen_addr = 127.0.0.1"; echo "listen_port = $((PGPORT + 1000))"; echo "unix_socket_dir ="
  echo "auth_type = trust"; echo "auth_file = $D/users"; echo "pool_mode = transaction"; echo "default_pool_size = 2"; echo "max_prepared_statements = 100"
  echo "logfile = $D/pb.log"; echo "pidfile = $D/pb.pid"
} > "$D/pb.ini"
"${PGBOUNCER:-pgbouncer}" -q -d "$D/pb.ini" > /dev/null 2>&1
for _ in $(seq 100); do pg_isready -q -h 127.0.0.1 -p $((PGPORT + 1000)) && break; sleep 0.1; done
for cache in 32 0; do
  pids=()
  [[ ${POOLED:-1} == 2 ]] || for c in 1 2 3 4; do LISTASK_CACHE=$cache PGPORT=$((PGPORT + 1000)) tmo 200 "$1" plain "$c" > "$D/plain.$c" 2>&1 & pids+=($!); done
  for p in "${pids[@]}"; do wait "$p" || red=1; done
  [[ ${POOLED:-1} == 2 ]] || cat "$D"/plain.*
  LISTASK_POOLED=1 LISTASK_CACHE=$cache PGPORT=$((PGPORT + 1000)) tmo 200 "$1" cases | sed 's/: cases/: pooled cases/'
  [[ ${PIPESTATUS[0]} == 0 ]] || red=1
done
exit $red
