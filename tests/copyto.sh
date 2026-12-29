#!/usr/bin/env bash
# COPY TO STDOUT, call by call, against PostgreSQL (tests/copyto): tests/copyto.sh BINARY, inside tests/pg.sh. CPG_PX (6161) and the six ports behind it are those of the proxy
# tests/copyto/px.pl, which decides what becomes of a cancel. Exits 1 on a wrong case.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
here=$(dirname "$0")
export CPG_PX=${CPG_PX:-6161}
rm -f "/tmp/copyto.$PGPORT".*
touch "/tmp/copyto.$PGPORT.cancels"
perl "$here/copyto/px.pl" "$CPG_PX" "$PGPORT" "/tmp/copyto.$PGPORT.cancels" &
px=$!
trap 'kill -9 $px 2> /dev/null; rm -f "/tmp/copyto.$PGPORT".*' EXIT
"$here/waitport.sh" "$CPG_PX" $px || exit 1
psql -X -q -v ON_ERROR_STOP=1 -h 127.0.0.1 -p "$PGPORT" -U postgres << 'S' || exit 1
CREATE TABLE src (id int8, t text, n numeric, b bytea, a text[]);
INSERT INTO src SELECT g, CASE g % 7 WHEN 0 THEN NULL WHEN 1 THEN '' WHEN 2 THEN E'a\tb\\c\nd"e,f\r' WHEN 3 THEN '\.' WHEN 4 THEN repeat('é', (g % 900)::int) ELSE 'x' || g END,
  g / 7.0, decode(repeat('00ff0a5c', (g % 50)::int), 'hex'), CASE WHEN g % 5 = 0 THEN ARRAY['a"b', NULL, 'NULL'] END FROM generate_series(1, 5000) g;
CREATE TABLE none (x int4);
CREATE TABLE kd (id int8, x int4);
CREATE TABLE ku (id int8 UNIQUE DEFERRABLE INITIALLY DEFERRED); INSERT INTO ku VALUES (-1);
CREATE TABLE locked (x int4);
CREATE FUNCTION tell(x int8) RETURNS int8 LANGUAGE plpgsql AS 'BEGIN RAISE NOTICE ''row %'', x; RETURN x; END';
CREATE ROLE plain;
S
tmo 300 "$1"
s=$?
"$here/gone.sh" "$px" || { echo "WRONG: copyto: the proxy is still there"; s=1; }
exit $s
