#!/usr/bin/env bash
# Composite types as parameters against PostgreSQL (tests/compsend): tests/compsend.sh BINARY, inside tests/pg.sh. COMPSEND_PARTS: the parts to run (all). POOLED=0: not through PgBouncer, POOLED=2: only through it.
# Exits 1 on a wrong case.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
source "$here/limit.sh"
psql -X -q -At -v ON_ERROR_STOP=1 -h 127.0.0.1 -p "$PGPORT" -U postgres -f "$here/compsend/types.sql" || exit 1
red=0
D=$(mktemp -d)
keep=
cut=
real=$PGPORT
other() { psql -X -q -At -h 127.0.0.1 -p "$real" -U postgres "$@"; }
# the other session: none, the one that does what the statement tells it (back), or the one that alters a type all the time (storm)
run() { # BINARY PART
  local by= s=0
  case $2 in back | blind) by=helper ;; storm) by=backs ;; esac
  if [[ -n $by ]]; then
    other -c "DELETE FROM stop" -c "DROP TYPE IF EXISTS zz CASCADE" -c "CREATE TYPE zz AS (a int8, b text)" || return 1
    other -c "CALL $by()" > "$D/other.log" 2>&1 &
    by=$!
  fi
  tmo 200 "$1" "$2" || s=1
  if [[ -n $by ]]; then
    other -c "INSERT INTO stop VALUES (1)" || s=1
    wait "$by" || { echo "WRONG the other session: $(tail -3 "$D/other.log" | tr '\n' ' ')"; s=1; }
  fi
  return $s
}
trap '[[ -z $keep ]] || kill -9 "$keep" 2> /dev/null; [[ -z $cut ]] || kill -9 "$cut" 2> /dev/null; [[ ! -f $D/pb.pid ]] || kill -9 "$(cat "$D/pb.pid")" 2> /dev/null; rm -rf "$D"' EXIT
if [[ ${POOLED:-1} != 2 ]]; then
  # a pooler that says nothing of itself, for the part first
  export COMPSEND_KEEP=$((PGPORT + 1100))
  perl "$here/compsend/keep.pl" "$COMPSEND_KEEP" "$PGPORT" &
  keep=$!
  "$here/waitport.sh" "$COMPSEND_KEEP" $keep || exit 1
  # and one that lets a type change in the middle of learnTypes(), for the part back
  export COMPSEND_CUT=$((PGPORT + 1200))
  perl "$here/compsend/cut.pl" "$COMPSEND_CUT" "$PGPORT" &
  cut=$!
  "$here/waitport.sh" "$COMPSEND_CUT" $cut || exit 1
  for part in ${COMPSEND_PARTS:-forms changes pool kept known first rests back blind storm}; do
    for cache in 32 0; do COMPSEND_CACHE=$cache run "$1" "$part" || red=1; done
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
for part in ${COMPSEND_PARTS:-forms changes kept known first rests back blind storm}; do
  for cache in 32 0; do
    COMPSEND_REAL=$PGPORT COMPSEND_CACHE=$cache PGPORT=$((PGPORT + 1000)) run "$1" "$part" | sed 's/^compsend: /compsend: pooled /'
    [[ ${PIPESTATUS[0]} == 0 ]] || red=1
  done
done
exit $red
