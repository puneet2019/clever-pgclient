#!/usr/bin/env bash
# The server behind PgBouncer is exchanged (tests/exchange/main.clvr, which reads what is internal, so it is built into a throwaway copy of the package): tests/exchange.sh [BUILD OPTIONS], inside tests/pg.sh. The second cluster is
# another tests/pg.sh on 127.0.0.2 with the same port. EXCHANGE_PARTS: the parts to run (all). Exits 1 on a wrong case.
set -uo pipefail
export CLEVER_ENGINE=${CLEVER_ENGINE:-lean}
cd "$(dirname "$0")/.."
source tests/limit.sh
if [[ ${1:-} != inside ]]; then
  if [[ -e /deps ]]; then deps=/deps; else deps=$(readlink -f ../deps); fi
  D=$(mktemp -d)
  trap 'rm -rf "$D"' EXIT
  cp -r src "$D/src"
  tests/asyncmain.sh tests/exchange/main.clvr "$D/src/exchange.clvr" || exit 1
  cat > "$D/clever.toml" << TOML
[package]
name = "pgclient"

[deps]
pgwire = { path = "$deps/pgwire", caps = [] }
sasl = { path = "$deps/sasl", caps = [] }
kdf = { path = "$deps/kdf", caps = [] }

[[bin]]
name = "exchange"
entry = "src/exchange.clvr"
TOML
  (cd "$D" && clever build --no-lock "$@" -o "$D/out" > "$D/build.log" 2>&1) || { cat "$D/build.log"; exit 1; }
  export EXD=$D
  PGADDR=127.0.0.2 tests/pg.sh tests/exchange.sh inside
  exit $?
fi
q() { local h=$1; shift; psql -X -q -At -v ON_ERROR_STOP=1 -h "$h" -p "$PGPORT" -U postgres -d shop "$@"; }
red=0
for w in 1 2; do
  perl tests/exchange/types.pl $w > "$EXD/types$w.sql"
  q 127.0.0.$w -f "$EXD/types$w.sql" > "$EXD/types$w.log" 2>&1 & pids[$w]=$!
done
for w in 1 2; do wait "${pids[$w]}" || { echo "WRONG exchange: the types of cluster $w"; tail -3 "$EXD/types$w.log"; exit 1; }; done
# the ground of all: the oid of t_T_V in the first is that of v_T_V in the second, and those of the cases are the same in both
q 127.0.0.1 -c "SELECT replace(typname, 't_', ''), oid FROM pg_type WHERE typname ~ '^t_[0-9_]+\$' OR typname IN ('d', 'r', 'mr', 'g', 'same', 'dd', 'rd', 'w', '_d', '_dd', 'e', 'ee', '_ee') ORDER BY 1" > "$EXD/oids1"
q 127.0.0.2 -c "SELECT replace(typname, 'v_', ''), oid FROM pg_type WHERE typname ~ '^v_[0-9_]+\$' OR typname IN ('d', 'r', 'mr', 'g', 'same', 'dd', 'rd', 'w', '_d', '_dd', 'e', 'ee', '_ee') ORDER BY 1" > "$EXD/oids2"
n=$(comm -12 <(sort "$EXD/oids1") <(sort "$EXD/oids2") | wc -l)
[[ $n == 209 ]] || { echo "WRONG exchange: $n types have one oid in both clusters (due: 196 of the matrix and 13)"; diff "$EXD/oids1" "$EXD/oids2" | head -40; red=1; }
pool=$((PGPORT + 1000))
printf '"postgres" ""\n' > "$EXD/users"
start() { # max_prepared_statements
  {
    echo "[databases]"
    echo "shop = host=127.0.0.1,127.0.0.2 port=$PGPORT dbname=shop pool_size=1"
    echo "both = host=127.0.0.1,127.0.0.2 port=$PGPORT dbname=shop pool_size=2"
    echo "[pgbouncer]"; echo "listen_addr = 127.0.0.1"; echo "listen_port = $pool"; echo "unix_socket_dir ="; echo "admin_users = postgres"; echo "auth_type = trust"; echo "auth_file = $EXD/users"
    echo "pool_mode = transaction"; echo "server_round_robin = 1"; echo "max_prepared_statements = $1"; echo "server_login_retry = 1"; echo "max_client_conn = 100"
    echo "logfile = $EXD/pb.log"; echo "pidfile = $EXD/pb.pid"
  } > "$EXD/pb.ini"
  "${PGBOUNCER:-pgbouncer}" -q -d "$EXD/pb.ini" > /dev/null 2>&1
  for _ in $(seq 100); do pg_isready -q -h 127.0.0.1 -p $pool && break; sleep 0.1; done
}
stop() { [[ ! -f $EXD/pb.pid ]] || { p=$(cat "$EXD/pb.pid"); kill -9 "$p" 2> /dev/null; while kill -0 "$p" 2> /dev/null; do sleep 0.05; done; rm -f "$EXD/pb.pid"; }; }
trap stop EXIT
# (1000: PgBouncer 1.26 announces it and the client keeps no more than that; the matrix has 420 statements) Without prepared statements in the pooler (0) a kept statement can meet a server that does not have it: the client repeats it, and the repeat needs a check of its own
for keeps in ${EXCHANGE_KEEPS:-1000 0}; do
  start "$keeps"
  for part in ${EXCHANGE_PARTS:-cases matrix turns pool}; do
    [[ $keeps == 0 && $part != turns ]] && continue
    tmo 200 "$EXD/out/exchange" "$part" "$PGPORT" "$pool" "$keeps" || red=1
  done
  stop
done
exit $red
