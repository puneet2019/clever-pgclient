#!/usr/bin/env bash
# COPY FROM behind PgBouncer in transaction mode, outside a transaction: twelve clients at once on three connections of the server, and beside them clients that are killed in a COPY (tests/copytx).
# tests/copytx.sh BINARY [ROUNDS] [SEED], inside tests/pg.sh. PB_PORT (6160) is the pooler's port, PGBOUNCER the program (pgbouncer). Exits 1 on a wrong case.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
here=$(dirname "$0")
bin=$1 rounds=${2:-40} seed=${3:-1} clients=12
export CPG_POOLPORT=${PB_PORT:-6160}
D=$(mktemp -d)
P=
trap 'touch "$D/stop"; [[ -z $P ]] || kill -9 "$P" 2> /dev/null; wait 2> /dev/null; rm -rf "$D"' EXIT
sql() { psql -X -q -At -v ON_ERROR_STOP=1 -h 127.0.0.1 -p "$PGPORT" -U postgres "$@"; }
cols="(cl int8, rn int8, sq int8 CHECK (sq >= 0), x text)"
sql -c "CREATE UNLOGGED TABLE everyone $cols" -c "CREATE INDEX ON everyone (cl, rn)" || exit 1
for i in $(seq $clients); do sql -c "CREATE UNLOGGED TABLE t$i $cols" || exit 1; done
printf '"postgres" ""\n' > "$D/users"
printf '%s\n' '[databases]' "postgres = host=127.0.0.1 port=$PGPORT" '[pgbouncer]' 'listen_addr = 127.0.0.1' "listen_port = $CPG_POOLPORT" 'unix_socket_dir =' \
  'auth_type = trust' "auth_file = $D/users" 'pool_mode = transaction' 'default_pool_size = 3' 'max_client_conn = 100' 'server_login_retry = 0.1' "logfile = $D/log" > "$D/ini"
"${PGBOUNCER:-pgbouncer}" -q "$D/ini" > /dev/null 2>&1 &
P=$!
"$here/waitport.sh" "$CPG_POOLPORT" "$P" || exit 1
# killed after 0.05 to 0.4 s, one after the other: ten at least
( n=100; while [[ ! -e $D/stop || $n -lt 110 ]]; do n=$((n + 1)); "$bin" leave $n $((seed * 1000 + n)) > /dev/null 2>&1 & k=$!; sleep "0.$(printf '%02d' $((n * 37 % 36 + 5)))"; kill -9 $k 2> /dev/null; wait $k 2> /dev/null; echo x >> "$D/killed"; done ) 2> /dev/null &
killer=$!
pids=()
for i in $(seq $clients); do tmo 200 "$bin" work "$i" "$rounds" "$seed" > "$D/c$i" 2>&1 & pids+=($!); done
bad=0
for p in "${pids[@]}"; do wait "$p" || bad=1; done
touch "$D/stop"
wait $killer 2> /dev/null
cat "$D"/c[0-9]*
killed=$(wc -l < "$D/killed" | tr -d ' ')
rows=$(sql -c "SELECT count(*) FROM (SELECT cl FROM everyone UNION ALL SELECT cl FROM t1) z WHERE cl > 100")
[[ $rows == 0 ]] || { bad=1; echo "WRONG: $rows rows of clients that were killed in their COPY"; }
[[ $killed -ge 10 ]] || { bad=1; echo "WRONG: only $killed clients were killed in a COPY"; }
"$here/gone.sh" "$P" || { bad=1; echo "WRONG: PgBouncer is still there"; }
P=
awk -v k="$killed" -v v="$("${PGBOUNCER:-pgbouncer}" --version | head -1)" -v b=$bad '/^copytx client/ { c += $4; s += $6; r += $9; f += $11; l += $13; w += $15; n++ }
  END { printf "copytx: %s, %d clients, %d COPYs, %d stored with %d rows, %d refused, %d left, %d clients killed, %d wrong: %s\n", v, n, c, s, r, f, l, k, w, b ? "WRONG" : "ok" }' "$D"/c[0-9]*
exit $bad
