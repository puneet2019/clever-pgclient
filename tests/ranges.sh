#!/usr/bin/env bash
# Ranges and multiranges against PostgreSQL (tests/ranges): tests/ranges.sh BINARY, inside tests/pg.sh. RANGES_PARTS: the parts to run (all). POOLED=0: not through PgBouncer. GATE_PORT (6150): the port of tests/listgate/gate.pl.
# Exits 1 on a wrong case.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
source "$here/limit.sh"
sql() { psql -X -q -At -v ON_ERROR_STOP=1 -h 127.0.0.1 -p "$PGPORT" -U postgres "$@"; }
sql -f "$here/ranges/tables.sql" -c 'CREATE SEQUENCE ran' || exit 1
D=$(mktemp -d)
export GATE=${GATE_PORT:-6150}
perl "$here/listgate/gate.pl" "$GATE" "$PGPORT" "$D" &
gate=$!
trap 'kill -9 $gate 2> /dev/null; [[ ! -f $D/pb.pid ]] || kill -9 "$(cat "$D/pb.pid")" 2> /dev/null; rm -rf "$D"' EXIT
"$here/waitport.sh" "$GATE" $gate || exit 1
# what another session does between the question and the statement
k=0
for t in tsrange:tstzrange tsmultirange:tstzmultirange int8range:int4range; do
  printf '%s\n' "psql -X -q -v ON_ERROR_STOP=1 -h 127.0.0.1 -p $PGPORT -U postgres -c 'DROP FUNCTION h$k(${t%:*}); CREATE FUNCTION h$k(${t#*:}) RETURNS text LANGUAGE sql AS \$\$ SELECT \$1::text \$\$'" > "$D/run$k.sh"
  k=$((k + 1))
done
red=0
# (tests/copyplants.sh: 2 is through PgBouncer only)
[[ ${POOLED:-1} != 2 ]] || RANGES_PARTS=" "
for part in ${RANGES_PARTS:-values cases change}; do
  for cache in 32 0; do RANGES_CACHE=$cache tmo 200 "$1" "$part" || red=1; done
done
[[ ! -e $D/runfailed ]] || { echo "WRONG change: the other session did not do its work"; red=1; }
"$here/gone.sh" $gate 2> /dev/null
[[ ${POOLED:-1} != 0 ]] || exit $red
# through PgBouncer in transaction mode with two connections of the server
printf '"postgres" ""\n' > "$D/users"
{
  echo "[databases]"; echo "postgres = host=127.0.0.1 port=$PGPORT"
  echo "[pgbouncer]"; echo "listen_addr = 127.0.0.1"; echo "listen_port = $((PGPORT + 1000))"; echo "unix_socket_dir ="
  echo "auth_type = trust"; echo "auth_file = $D/users"; echo "pool_mode = transaction"; echo "default_pool_size = 2"; echo "max_prepared_statements = 100"
  echo "logfile = $D/pb.log"; echo "pidfile = $D/pb.pid"
} > "$D/pb.ini"
"${PGBOUNCER:-pgbouncer}" -q -d "$D/pb.ini" > /dev/null 2>&1
for _ in $(seq 100); do pg_isready -q -h 127.0.0.1 -p $((PGPORT + 1000)) && break; sleep 0.1; done
for cache in 32 0; do RANGES_REAL=$PGPORT RANGES_CACHE=$cache PGPORT=$((PGPORT + 1000)) tmo 200 "$1" pooled || red=1; done
exit $red
