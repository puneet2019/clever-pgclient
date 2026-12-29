#!/usr/bin/env bash
# tests/pool/bouncer.sh PROGRAM HERD MODE (inside tests/pg.sh, from tests/pool.sh bouncer): PgBouncer in transaction mode, once keeping statements
# by their text (200) and once not (0). Behind each: PROGRAM with two connections to the server, and the 24 tasks of HERD with three
# (MODE 0: blocking, 1: suspended), whose two controls must go wrong: SET in place of SET LOCAL, and the cache on where PgBouncer keeps statements
set -euo pipefail
D=$(mktemp -d)
trap 'for p in "$D"/*.pid; do [[ -e $p ]] && kill "$(cat "$p")" 2> /dev/null; done; rm -rf "$D"' EXIT
psql -X -q -v ON_ERROR_STOP=1 -h 127.0.0.1 -p "$PGPORT" -U postgres -d shop -f tests/pool/types.sql > /dev/null
printf '"postgres" ""\n' > "$D/users"
base=${PB_PORT:-6600}
# KEEP SIZE PORT: a PgBouncer with SIZE connections to the server
bouncer() {
  local keep=$1 size=$2 port=$3
  printf '%s\n' '[databases]' "shop = host=127.0.0.1 port=$PGPORT" '[pgbouncer]' 'listen_addr = 127.0.0.1' "listen_port = $port" 'unix_socket_dir =' \
    'auth_type = trust' "auth_file = $D/users" 'pool_mode = transaction' "default_pool_size = $size" "logfile = $D/$port.log" "pidfile = $D/$port.pid" \
    "max_prepared_statements = $keep" > "$D/$port.ini"
  "${PGBOUNCER:-pgbouncer}" -q -d "$D/$port.ini"
  for _ in $(seq 100); do pg_isready -q -h 127.0.0.1 -p "$port" && break; sleep 0.1; done
  echo "PgBouncer, max_prepared_statements = $keep, default_pool_size = $size"
}
st=0
for keep in 200 0; do
  port=$((base + (keep > 0)))
  bouncer "$keep" 2 "$port"
  told=$(perl tests/pooler/params.pl "$port" shop | grep -c "^pgbouncer.max_prepared_statements=$keep$" || true)
  echo "it announces that: $told"
  "$1" "$port" $((keep > 0)) "$told" || st=1
  port=$((port + 2))
  bouncer "$keep" 3 "$port"
  for never in 0 1; do "$2" "$port" "$3" "$never" 0 0 60 || st=1; done
  # the controls last: what SET leaves behind stays in the connections of PgBouncer
  if [[ $keep -gt 0 ]]; then "$2" "$port" "$3" 0 16 0 20 || st=1; fi
  "$2" "$port" "$3" 1 0 1 20 || st=1
done
exit $st
