#!/usr/bin/env bash
# mayHaveRun by enumeration (tests/serieskept): every series of length 1 to 3 of eleven statements, batch, pipeline and script, in four contexts and six ways out, and with a cut behind each whole
# message to the server and to the client; the oracle is a second connection that reads the table. A row behind "failure, mayHaveRun false" is HIDDEN, a series that worked without its rows is MISSING; needless
# trues are counted for each kind, none may be in the exact region. SK_ALL=1 takes every series of length 3 (the default takes every 11th). tests/serieskept.sh BINARY, inside tests/pg.sh.
set -uo pipefail
bad=0
bin=$1
dir=$(dirname "$0")
out=$(dirname "$bin")
# The limit of 1900 s is about three times what the part takes on an x86-64 machine (--full: the run 333 s with the four processes at once, the cut about 630 s); an ARM64 laptop needs 17 s and 92 s.
# runpar NAME ARGS..: the three kinds and the directed cases in four processes at once (SK_KIND=1..3 each in a table and under an application_name of its own, 4 the directed cases), each under its time limit (SK_LIMIT
# seconds, per process). A process that the limit stops (exit code 124) says so in one line, with what it had printed; every part says how long it took.
runpar() {
  local name=$1; shift
  local t0=$SECONDS k rc pids=()
  for k in 1 2 3 4; do
    ( SK_KIND=$k timeout "${SK_LIMIT:-1900}" "$bin" "$@" > "$out/serieskept.$name.$k.log" 2>&1 < /dev/null; echo $? > "$out/serieskept.$name.$k.rc" ) &
    pids+=($!)
  done
  wait "${pids[@]}"
  for k in 1 2 3 4; do
    rc=$(cat "$out/serieskept.$name.$k.rc")
    if [[ $rc == 124 ]]; then
      echo "   serieskept $name: process $k STOPPED by its limit of ${SK_LIMIT:-1900} s (it had printed $(grep -ac '^serieskept' "$out/serieskept.$name.$k.log") result lines)"; bad=1
    elif [[ $rc != 0 ]]; then bad=1; fi
    grep -a '^serieskept' "$out/serieskept.$name.$k.log" | cut -c1-260 | sed 's/^/   /'
    grep -a '^HIDDEN\|^MISSING\|^NEEDLESS\|^WRONG\|^no login\|^setup' "$out/serieskept.$name.$k.log" | head -8 | cut -c1-260 | sed 's/^/   /'
  done
  echo "   serieskept $name: took $((SECONDS - t0)) s"
}
# the roles and tables of the kinds, made before the processes start (they would race to make them)
psql -X -q -h 127.0.0.1 -p "$PGPORT" -U postgres -d postgres > /dev/null 2>&1 << 'SQL'
CREATE TABLE IF NOT EXISTS sk (id int8 PRIMARY KEY);
INSERT INTO sk VALUES (0) ON CONFLICT DO NOTHING;
CREATE ROLE sk1 LOGIN SUPERUSER; CREATE ROLE sk2 LOGIN SUPERUSER; CREATE ROLE sk3 LOGIN SUPERUSER;
CREATE TABLE IF NOT EXISTS sk1 (id int8 PRIMARY KEY); CREATE TABLE IF NOT EXISTS sk2 (id int8 PRIMARY KEY); CREATE TABLE IF NOT EXISTS sk3 (id int8 PRIMARY KEY);
INSERT INTO sk1 VALUES (0) ON CONFLICT DO NOTHING; INSERT INTO sk2 VALUES (0) ON CONFLICT DO NOTHING; INSERT INTO sk3 VALUES (0) ON CONFLICT DO NOTHING;
SQL
gone() { "$dir/gone.sh" "$@" || { echo "   WRONG: a process of this suite is still there after it was stopped: $*"; bad=1; }; }
[[ ${SK_ONLY:-} == cut ]] || runpar run run
perl "$dir/kill/cut.pl" 6196 "$PGPORT" > /dev/null 2>&1 &
cutter=$!
"$dir/waitport.sh" 6196 $cutter || exit 1
runpar cut cut 6196
gone "$cutter"
[[ $bad == 0 ]] || exit 1
