#!/usr/bin/env bash
# Lists in typed rows against PostgreSQL (tests/copylists): tests/copylists.sh BINARY [ROWS] [SEED], inside tests/pg.sh; the random lists once more through a PgBouncer of its own (POOLED=0: not). Exits 1 on a wrong case.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
sql() { psql -X -q -v ON_ERROR_STOP=1 -h 127.0.0.1 -p "$PGPORT" -U postgres "$@"; }
types() {
  sql -d "$1" << 'S' || exit 1
CREATE TYPE mood AS ENUM ('sad', 'ok', 'so "so"');
CREATE TYPE seven AS ENUM ('7');
CREATE DOMAIN seven2 AS seven;
CREATE DOMAIN mood2 AS mood;
CREATE DOMAIN posint AS int4 CHECK (VALUE > 0);
CREATE DOMAIN word AS text;
CREATE DOMAIN day AS date;
CREATE DOMAIN money2 AS numeric(10,2);
CREATE DOMAIN four AS int4[];
CREATE DOMAIN doc AS xml;
CREATE TYPE pair AS (x int4, y text);
CREATE TYPE ct; CREATE FUNCTION ct_in(cstring) RETURNS ct LANGUAGE internal IMMUTABLE STRICT AS 'textin'; CREATE FUNCTION ct_out(ct) RETURNS cstring LANGUAGE internal IMMUTABLE STRICT AS 'textout';
CREATE FUNCTION ct_recv(internal) RETURNS ct LANGUAGE internal STABLE STRICT AS 'textrecv'; CREATE FUNCTION ct_send(ct) RETURNS bytea LANGUAGE internal STABLE STRICT AS 'textsend';
CREATE TYPE ct (INPUT = ct_in, OUTPUT = ct_out, RECEIVE = ct_recv, SEND = ct_send, LIKE = text, CATEGORY = 'S');
CREATE TYPE loud; CREATE FUNCTION loud_in(cstring) RETURNS loud LANGUAGE internal IMMUTABLE STRICT AS 'byteain'; CREATE FUNCTION loud_out(loud) RETURNS cstring LANGUAGE internal IMMUTABLE STRICT AS 'textout';
CREATE FUNCTION loud_recv(internal) RETURNS loud LANGUAGE internal STABLE STRICT AS 'textrecv'; CREATE FUNCTION loud_send(loud) RETURNS bytea LANGUAGE internal STABLE STRICT AS 'textsend';
CREATE TYPE loud (INPUT = loud_in, OUTPUT = loud_out, RECEIVE = loud_recv, SEND = loud_send, LIKE = text, CATEGORY = 'S');
S
}
types postgres
tmo 300 "$1" "${2:-60}" "${3:-1}"; s=$?
[[ ${POOLED:-1} == 1 ]] || exit $s
sql -d postgres -c 'CREATE DATABASE pooled' && types pooled
D=$(mktemp -d)
trap '[[ ! -f $D/pb.pid ]] || kill -9 "$(cat "$D/pb.pid")" 2> /dev/null; rm -rf "$D"' EXIT
printf '"postgres" ""\n' > "$D/users"
{
  echo "[databases]"; echo "postgres = host=127.0.0.1 port=$PGPORT dbname=pooled"
  echo "[pgbouncer]"; echo "listen_addr = 127.0.0.1"; echo "listen_port = $((PGPORT + 1000))"; echo "unix_socket_dir ="
  echo "auth_type = trust"; echo "auth_file = $D/users"; echo "pool_mode = transaction"; echo "default_pool_size = 2"
  echo "logfile = $D/pb.log"; echo "pidfile = $D/pb.pid"
} > "$D/pb.ini"
"${PGBOUNCER:-pgbouncer}" -q -d "$D/pb.ini" > /dev/null 2>&1
for _ in $(seq 100); do pg_isready -q -h 127.0.0.1 -p $((PGPORT + 1000)) && break; sleep 0.1; done
VIA_POOLER=1 PGPORT=$((PGPORT + 1000)) tmo 200 "$1" 20 "$((${3:-1} + 7))" || s=1
exit $s
