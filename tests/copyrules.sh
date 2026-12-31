#!/usr/bin/env bash
# The rules of typed rows, one by one and in random rows (tests/copyrules): tests/copyrules.sh BINARY [COPIES] [SEED], inside tests/pg.sh. Exits 1 on a wrong case.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
psql -X -q -v ON_ERROR_STOP=1 -h 127.0.0.1 -p "$PGPORT" -U postgres << 'S' || exit 1
CREATE TABLE mix (c int4, k int4, t text, n numeric, a int2[], w text[], j jsonb, u int8); CREATE INDEX ON mix (c);
CREATE TABLE pairs (x int4, y int4);
CREATE TABLE notes (n int4, t text);
CREATE TABLE big (y bytea, j jsonb, w text[]);
CREATE TYPE byterange AS RANGE (subtype = bytea); CREATE TABLE bigr (r byterange, m bytemultirange);
CREATE TABLE money (m numeric(4,2));
CREATE TABLE must (x int4 NOT NULL);
CREATE TABLE spans (i interval);
CREATE TABLE "to" (program int4);
DO $$ BEGIN EXECUTE (SELECT 'CREATE TABLE many (' || string_agg('c' || i || ' int4', ', ' ORDER BY i) || ')' FROM generate_series(1, 1600) i); END $$;
CREATE TABLE slow (n int4, t text);
CREATE FUNCTION nap() RETURNS trigger LANGUAGE plpgsql AS 'BEGIN PERFORM pg_sleep(0.01); RETURN NEW; END';
CREATE TRIGGER nap BEFORE INSERT ON slow FOR EACH ROW EXECUTE FUNCTION nap();
S
tmo 300 "$1" "${2:-300}" "${3:-1}"
