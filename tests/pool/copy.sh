#!/usr/bin/env bash
# tests/pool/copy.sh PROGRAM FORM (inside tests/pg.sh, from tests/pool.sh copy): COPY FROM in a pool, against PostgreSQL and behind PgBouncer in transaction mode (inside
# transactions only) with three connections to the server; blocking and suspended. PB_PORT + 8 is PgBouncer's port. FORM is a word for the lines.
set -euo pipefail
source tests/limit.sh
D=$(mktemp -d)
P=
trap '[[ -z $P ]] || kill -9 $P 2> /dev/null; rm -rf "$D"' EXIT
port=$((${PB_PORT:-6600} + 8))
printf '"postgres" ""\n' > "$D/users"
printf '%s\n' '[databases]' "shop = host=127.0.0.1 port=$PGPORT" '[pgbouncer]' 'listen_addr = 127.0.0.1' "listen_port = $port" 'unix_socket_dir =' \
  'auth_type = trust' "auth_file = $D/users" 'pool_mode = transaction' 'default_pool_size = 3' "logfile = $D/log" > "$D/ini"
"${PGBOUNCER:-pgbouncer}" -q "$D/ini" > /dev/null 2>&1 &
P=$!
tests/waitport.sh $port $P
st=0
for hold in 1 0; do
  for behind in 0 1; do
    r=0
    lost0=$(grep -c 'synchronization was lost' "$PGLOG" || true)
    if [[ $behind == 1 ]]; then tmo 120 "$1" "$port" 1 $hold "${COPY_MS:-3000}" "$PGPORT" > "$D/out" 2>&1 || r=1
    else tmo 120 "$1" "$PGPORT" 0 $hold "${COPY_MS:-3000}" "$PGPORT" > "$D/out" 2>&1 || r=1; fi
    grep -v '^pool copy' "$D/out" || true
    # whoever closes a connection in a COPY says CopyFail first: a Terminate or the end of the stream among the data is a broken protocol to the server. (PgBouncer 1.24.1 does that to
    # its own connection to the server when a client leaves; nothing is stored then either.)
    sleep 0.2
    lost=$(($(grep -c 'synchronization was lost' "$PGLOG" || true) - lost0))
    [[ $behind == 1 || $lost == 0 ]] || { r=1; echo "WRONG: $lost connections were closed among the data without a CopyFail"; }
    echo "lost synchronization, $2 behind=$behind: $lost"
    line=$(grep '^pool copy' "$D/out" || echo "pool copy: no end, WRONG")
    echo "$line, $2 $([[ $hold == 1 ]] && echo blocking || echo suspended) $([[ $behind == 1 ]] && echo 'behind PgBouncer' || echo direct): $([[ $r == 0 ]] && echo ok || echo WRONG)"
    [[ $r == 0 ]] || st=1
  done
done
exit $st
