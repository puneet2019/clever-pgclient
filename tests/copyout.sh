#!/usr/bin/env bash
# What a COPY did outside the database (tests/copyout): tests/copyout.sh BINARY, inside tests/pg.sh. CUT_PORT (6142) is the port of the proxy. Exits 1 on a wrong case.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
here=$(dirname "$0")
export CPG_CUTPORT=${CUT_PORT:-6142}
rm -f "/tmp/copyout.$PGPORT".*
psql -X -q -v ON_ERROR_STOP=1 -h 127.0.0.1 -p "$PGPORT" -U postgres << 'S' || exit 1
CREATE TABLE cc (id int8, x int4);
CREATE TABLE tt (id int8, "to" int4);
-- fails with the SQLSTATE at its row 4000
CREATE FUNCTION fails(g int, code text) RETURNS int LANGUAGE plpgsql AS 'BEGIN
  IF g = 4000 THEN RAISE EXCEPTION ''row 4000'' USING ERRCODE = code; END IF;
  RETURN g; END';
CREATE FUNCTION outside(f text, k int) RETURNS int LANGUAGE plpgsql AS 'BEGIN
  EXECUTE format(''COPY (SELECT 1) TO %L'', f);
  IF k = 1 THEN PERFORM pg_terminate_backend(pg_backend_pid()); END IF;
  RETURN 1 / k - 1 + 1 / (k - k); END';
-- ends its own session once the program has written its file (the program gets the signal too)
CREATE FUNCTION ended(f text) RETURNS bool LANGUAGE plpgsql AS 'BEGIN
  WHILE coalesce((SELECT size FROM pg_stat_file(f, true)), 0) = 0 LOOP PERFORM pg_sleep(0.01); END LOOP;
  RETURN pg_terminate_backend(pg_backend_pid()); END';
S
perl "$here/kill/cut.pl" "$CPG_CUTPORT" "$PGPORT" &
cutter=$!
trap 'kill -9 $cutter 2> /dev/null; rm -f "/tmp/copyout.$PGPORT".*' EXIT
"$here/waitport.sh" "$CPG_CUTPORT" $cutter || exit 1
tmo 120 "$1"
s=$?
"$here/gone.sh" "$cutter" || { echo "WRONG: copyout: the proxy is still there"; s=1; }
exit $s
