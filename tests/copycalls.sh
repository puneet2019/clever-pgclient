#!/usr/bin/env bash
# COPY FROM, call by call, against PostgreSQL (tests/copycalls): tests/copycalls.sh BINARY, inside tests/pg.sh. Exits 1 on a wrong case.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
psql -X -q -v ON_ERROR_STOP=1 -h 127.0.0.1 -p "$PGPORT" -U postgres << 'S' || exit 1
CREATE TABLE cc (id int8, x int4); CREATE INDEX ON cc (id);
CREATE TABLE locked (id int8);
CREATE TABLE slow (id int8);
CREATE FUNCTION nap() RETURNS trigger LANGUAGE plpgsql AS 'BEGIN PERFORM pg_sleep(3); RETURN NULL; END';
CREATE CONSTRAINT TRIGGER nap AFTER INSERT ON slow DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION nap();
CREATE TABLE words (n int4, t text);
CREATE TABLE rls (id int8); ALTER TABLE rls ENABLE ROW LEVEL SECURITY;
CREATE ROLE plain; GRANT ALL ON rls TO plain;
COPY (SELECT 7, 1) TO '/tmp/copycalls.in';
S
tmo 120 "$1"
