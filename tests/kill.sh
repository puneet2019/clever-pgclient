#!/usr/bin/env bash
# mayHaveRun against the table (tests/kill, kill test): a proxy (tests/kill/cut.pl) cuts the
# connection after K bytes to the server (c2s), K bytes to the client (s2c), or kills the server's session
# K * 0.2 ms after the statement began (kill); nine kinds of statement in three ways of calling; afterwards
# the table says whether the statement took effect, and mayHaveRun must not have said no then.
# tests/kill.sh BINARY: runs inside tests/pg.sh. Exits 1 on a wrong case.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bin=$1
psql -X -q -h 127.0.0.1 -p "$PGPORT" -U postgres << 'S'
CREATE TABLE r (id int8); CREATE SEQUENCE sq;
CREATE TABLE rd (id int8 PRIMARY KEY, x int8 REFERENCES rd DEFERRABLE INITIALLY DEFERRED);
CREATE PROCEDURE pcommit(i int8) LANGUAGE plpgsql AS 'BEGIN INSERT INTO r VALUES (i); COMMIT; END';
CREATE PROCEDURE pcommitfail(i int8) LANGUAGE plpgsql AS 'BEGIN INSERT INTO r VALUES (i); COMMIT; PERFORM 1/0; END';
CREATE FUNCTION fins(i int8) RETURNS int8 LANGUAGE sql AS 'INSERT INTO r VALUES (i) RETURNING id';
S
cut=${CUT_PORT:-6100}
export CPG_CUTPORT=$cut
perl "$(dirname "$0")/kill/cut.pl" "$cut" "$PGPORT" &
cutter=$!
"$(dirname "$0")/waitport.sh" "$cut" $cutter || exit 1
bad=0
gone() { "$(dirname "$0")/gone.sh" "$@" || { echo "   WRONG: a process of this suite is still there after it was stopped: $*"; bad=1; }; }
for mode in c2s s2c kill; do
  # s2c to byte 110, past the first rows (a loss after a row has arrived); c2s from byte 60 on: the statements are 90 to 130 bytes, and the last 5 are the Sync (the cut that leaves the Execute whole is the one that matters)
  case $mode in kill) f=0 t=10 ;; c2s) f=60 t=135 ;; *) f=0 t=110 ;; esac
  # (30 s alone, 170 s beside 12 busy loops on six processors: the limit only catches a program that hangs)
  tmo 200 "$bin" "$mode" "$f" "$t" > "$(dirname "$bin")/kill.$mode.log" 2>&1 || { bad=1; echo "   kill $mode: FAILED"; cat "$(dirname "$bin")/kill.$mode.log"; continue; }
  echo "   kill $mode: $(tail -1 "$(dirname "$bin")/kill.$mode.log")"
done
# whole transactions (tests/txkill): cut after every byte sent and every byte of the answer, and killed
for mode in c2s s2c kill; do
  case $mode in kill) f=0 t=40 ;; c2s) f=0 t=330 ;; *) f=0 t=260 ;; esac
  txb=$(dirname "$bin")/../txkill/txkill
  tmo 300 "$txb" "$mode" "$f" "$t" > "$(dirname "$bin")/txkill.$mode.log" 2>&1 || { bad=1; echo "   txkill $mode: FAILED"; cat "$(dirname "$bin")/txkill.$mode.log"; continue; }
  echo "   txkill $mode: $(tail -1 "$(dirname "$bin")/txkill.$mode.log")"
done
gone "$cutter"
exit $bad
