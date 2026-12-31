#!/usr/bin/env bash
# Composite types of the database against PostgreSQL (tests/composites): tests/composites.sh BINARY, inside tests/pg.sh. COMPOSITES_PARTS: the parts to run (all). POOLED=0: not through PgBouncer.
# COMPOSITES_SEEDS: the seeds of the random types (1 2 3). Exits 1 on a wrong case.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
source "$here/limit.sh"
psql -X -q -At -v ON_ERROR_STOP=1 -h 127.0.0.1 -p "$PGPORT" -U postgres -f "$here/composites/types.sql" || exit 1
red=0
for part in ${COMPOSITES_PARTS:-values cases change trees}; do
  for cache in 32 0; do
    if [[ $part == trees ]]; then
      for seed in ${COMPOSITES_SEEDS:-1 2 3}; do COMPOSITES_SEED=$seed COMPOSITES_CACHE=$cache tmo 200 "$1" "$part" || red=1; done
    else
      COMPOSITES_CACHE=$cache tmo 200 "$1" "$part" || red=1
    fi
  done
done
[[ ${POOLED:-1} != 0 ]] || exit $red
# through PgBouncer in transaction mode with two connections of the server; the other session works at the server itself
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
for part in values change; do
  for cache in 32 0; do
    COMPOSITES_REAL=$PGPORT COMPOSITES_CACHE=$cache PGPORT=$((PGPORT + 1000)) tmo 200 "$1" "$part" | sed 's/^composites: /composites: pooled /'
    [[ ${PIPESTATUS[0]} == 0 ]] || red=1
  done
done
exit $red
