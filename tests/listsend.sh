#!/usr/bin/env bash
# Lists as parameters, against PostgreSQL (tests/listsend): tests/listsend.sh BINARY, inside tests/pg.sh. Exits 1 on a wrong case.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
psql -X -q -v ON_ERROR_STOP=1 -h 127.0.0.1 -p "$PGPORT" -U postgres << 'S' || exit 1
CREATE TABLE t (id int4, d date, ds date[], tx text);
INSERT INTO t VALUES (1, '2026-01-02', '{2026-01-02,2026-01-03}', 'a'), (2, '2026-01-03', '{}', 'b'), (3, NULL, NULL, NULL);
CREATE FUNCTION f(text) RETURNS text LANGUAGE sql AS $$ SELECT 'a text' $$;
CREATE FUNCTION f(date[]) RETURNS text LANGUAGE sql AS $$ SELECT 'a list of ' || coalesce(cardinality($1)::text, 'NULL') $$;
CREATE TABLE n (k int4, i4 int4[], f8 float8[], i1 int4, f1 float8);
CREATE SEQUENCE ran;
CREATE FUNCTION runs() RETURNS int8 LANGUAGE sql AS $$ SELECT CASE WHEN is_called THEN last_value ELSE 0 END FROM ran $$;
S
tmo 200 "$1"
