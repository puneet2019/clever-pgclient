#!/usr/bin/env bash
# Runs a command against a PostgreSQL 17 server of its own on 127.0.0.1:$PGPORT (5432 unless set), one that is gone
# afterwards: tests/pg.sh CMD [ARG..]. Needs initdb, postgres and psql on PATH. Roles: `app`
# (SCRAM, password `correct horse`, owns the database `shop`), `carol` (password in clear, for the
# server that asks for it), `postgres` and everybody else without a password (trust). PGADDR: another address than 127.0.0.1.
# Databases: shop (users and accounts), latin (LATIN1, empty). CMD sees PGPORT and PGLOG (the server's log).
set -euo pipefail
port=${PGPORT:-5432}
addr=${PGADDR:-127.0.0.1}
D=$(mktemp -d)
P=
# the server and all its processes are gone before its directory goes (a killed postmaster leaves processes that still write)
trap '[[ -z $P ]] || pg_ctl -D "$D/pg" stop -m immediate -w -t 20 > /dev/null 2>&1 || kill -9 "$P" 2> /dev/null || true; left=$(pgrep -f "$D/" | xargs || true); [[ -z $left ]] || { echo "WRONG: processes of this run are still there: $left" >&2; pkill -9 -f "$D/"; }; rm -rf "$D" || true; [[ -z $left ]] || exit 1' EXIT
initdb -D "$D/pg" -U postgres -A trust -E UTF8 --locale=C --no-sync > "$D/initdb.log" 2>&1 \
  || { cat "$D/initdb.log"; exit 1; }
{ echo 'host all app 127.0.0.1/32 scram-sha-256'
  echo 'host all carol 127.0.0.1/32 password'
  echo 'host all slow 127.0.0.1/32 scram-sha-256'
  cat "$D/pg/pg_hba.conf"; } > "$D/hba"
cp "$D/hba" "$D/pg/pg_hba.conf"
postgres -D "$D/pg" -p $port -h "${PGLISTEN:-$addr}" -k "$D" -c fsync=off -c max_connections=100 -c max_prepared_transactions=5 -c log_min_messages=${PGLOGLEVEL:-warning} \
  > "$D/pg.log" 2>&1 &
P=$!
disown
for _ in $(seq 100); do pg_isready -q -U postgres -h $addr -p $port && break; sleep 0.1; done
sql() { psql -X -q -v ON_ERROR_STOP=1 -h $addr -p $port -U postgres "$@"; }
sql -d postgres << 'SQL' > "$D/setup.log" 2>&1 || { cat "$D/setup.log"; exit 1; }
CREATE ROLE app LOGIN PASSWORD 'correct horse';
CREATE ROLE carol LOGIN PASSWORD 'in the clear';
SET scram_iterations = 1000000;
CREATE ROLE slow LOGIN PASSWORD 'many rounds';
CREATE DATABASE shop OWNER app;
CREATE DATABASE latin ENCODING 'LATIN1' TEMPLATE template0 LC_COLLATE 'C' LC_CTYPE 'C';
SQL
sql -d shop << 'SQL' >> "$D/setup.log" 2>&1 || { cat "$D/setup.log"; exit 1; }
CREATE TABLE users (id bigserial PRIMARY KEY, name text NOT NULL, email text UNIQUE, age int8);
INSERT INTO users (id, name, email, age) VALUES (101, 'ada', 'ada@example.org', 36),
  (102, 'grace', NULL, 45), (103, 'linus', 'linus@example.org', NULL);
SELECT setval('users_id_seq', 200);
CREATE TABLE accounts (id int8 PRIMARY KEY, balance int8 NOT NULL);
INSERT INTO accounts SELECT g, 100 FROM generate_series(1, 10) g;
CREATE TABLE jobs (id int8 PRIMARY KEY, state text NOT NULL);
CREATE TABLE points (x int4, y float8);
INSERT INTO jobs SELECT g, 'new' FROM generate_series(1, 6) g;
ALTER TABLE jobs OWNER TO app;
ALTER TABLE users OWNER TO app;
ALTER TABLE accounts OWNER TO app;
ALTER TABLE points OWNER TO app;
ALTER SEQUENCE users_id_seq OWNER TO app;
SQL
export PGPORT=$port
export PGLOG="$D/pg.log"
"$@" || { s=$?; echo "--- server log:"; grep -v " DEBUG:" "$D/pg.log" | tail -20; exit $s; }
