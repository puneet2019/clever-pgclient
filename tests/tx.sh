#!/usr/bin/env bash
# tests/tx.sh BINARY, inside tests/pg.sh. The state table, the rules and the races run against
# the real server; begin() and the lost COMMIT against the scripted one (tests/tx/srv3.pl), whose trace of the
# flights it was sent is compared with what the design says: nothing before the first statement, then BEGIN and the
# statement before one Sync, then COMMIT in a flight of its own. Exits 1 if anything is wrong.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bin=$1
dir=$(dirname "$0")/tx
out=$(dirname "$bin")
bad=0
gone() { "$(dirname "$0")/gone.sh" "$@" || { echo "   WRONG: a process of this suite is still there after it was stopped: $*"; bad=1; }; }
one() { # NAME ARG..: a mode against the real server (trand-N: the random blocks, N the seed)
  local name=$1
  shift
  local b=$bin
  [[ $name == trand-* ]] && b=$out/../trand/trand
  [[ $name == gh ]] && b=$out/../gh/gh
  [[ $name == kept-* ]] && b=$bin
  tmo 120 "$b" "$@" > "$out/tx.$name.log" 2>&1
  local s=$?
  echo "   tx $name: $(tail -1 "$out/tx.$name.log") [exit $s]"
  if [[ $s != 0 ]]; then
    grep -v '^ok ' "$out/tx.$name.log"
    bad=1
  fi
  return "$s"
}
# the race goes first and alone: a deadlock is found by a timer, and a busy server finds it late
one race race || bad=1
# the random blocks need their tables; then three programs side by side
psql -X -q -h 127.0.0.1 -p "$PGPORT" -U postgres > /dev/null 2>&1 << 'SQL'
CREATE TABLE a (id int8, tx xid8 DEFAULT pg_current_xact_id()); CREATE INDEX ON a (id);
CREATE TABLE u (id int8 PRIMARY KEY); INSERT INTO u VALUES (1);
CREATE TABLE d (id int8, x int8 REFERENCES u DEFERRABLE INITIALLY DEFERRED);
CREATE FUNCTION raise40001() RETURNS int LANGUAGE plpgsql AS $$ BEGIN RAISE EXCEPTION USING ERRCODE = '40001'; END $$;
CREATE SEQUENCE tw;
CREATE FUNCTION raise40001_twice() RETURNS int LANGUAGE plpgsql AS $$ BEGIN IF nextval('tw') <= 2 THEN RAISE EXCEPTION USING ERRCODE = '40001'; END IF; RETURN 1; END $$;
CREATE TABLE q (id int8);
CREATE FUNCTION qt() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN PERFORM raise40001_twice(); RETURN NULL; END $$;
CREATE CONSTRAINT TRIGGER qq AFTER INSERT ON q DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION qt();
SQL
# more cases: alone too (it counts the sessions that are idle in a transaction)
one third third || bad=1
# cases (copies, the block's own rollback(), a session the server ended)
one gh gh || bad=1
one fourth fourth || bad=1
# the block ends its own transaction and the connection is cut after every byte, through the proxy of tests/kill
perl "$dir/../kill/cut.pl" 6101 "$PGPORT" &
cutter=$!
"$(dirname "$0")/waitport.sh" 6101 $cutter || exit 1
one kept-c kept c 150 300 || bad=1
one kept-s kept s 100 260 || bad=1
gone "$cutter"
# descriptors: 300 blocks in which a copy took over, with 50 open files at most
fds() { ( ulimit -n 50; tmo 120 "$bin" fds 300 > "$out/tx.fds.log" 2>&1 ); }
fds
s=$?
echo "   tx fds: $(tail -1 "$out/tx.fds.log") [exit $s]"
if [[ $s != 0 ]]; then grep -v '^ok ' "$out/tx.fds.log"; bad=1; fi
# real cancels: two sessions call pg_cancel_backend on the connection named `victim` while it runs transactions
# (one transaction sees pg_stat_activity as it was at its first look: without pg_stat_clear_snapshot() a session that looks before `victim` has connected never finds it)
canceller() {
  PGAPPNAME=canceller psql -X -q -h 127.0.0.1 -p "$PGPORT" -U postgres -c "DO \$\$ DECLARE t timestamptz := clock_timestamp(); BEGIN WHILE clock_timestamp() < t + interval '25 s' LOOP PERFORM pg_stat_clear_snapshot(); PERFORM pg_cancel_backend(pid) FROM pg_stat_activity WHERE application_name = 'victim'; PERFORM pg_sleep(0.0002); END LOOP; END \$\$" > /dev/null 2>&1
}
canceller &
c1=$!
canceller &
c2=$!
for _ in $(seq 200); do
  [[ $(psql -X -q -At -h 127.0.0.1 -p "$PGPORT" -U postgres -c "SELECT count(*) FROM pg_stat_activity WHERE application_name = 'canceller' AND state = 'active'" 2> /dev/null) == 2 ]] && break
  sleep 0.05
done
one cancel cancel 2500 || bad=1
gone "$c1" "$c2"
wait "$c1" "$c2" 2> /dev/null
# the client of a canceller is gone, its session in the server goes on with its loop (25 s): ended here, and looked at, so that it does not cancel or end a session of the next case
for _ in 1 2 3 4 5 6 7 8 9 10; do
  n=$(psql -X -q -At -h 127.0.0.1 -p "$PGPORT" -U postgres -c "SELECT count(*) FROM pg_stat_activity WHERE application_name = 'canceller' AND pid <> pg_backend_pid()" 2> /dev/null)
  [[ ${n:-1} == 0 ]] && break
  psql -X -q -h 127.0.0.1 -p "$PGPORT" -U postgres -c "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE application_name = 'canceller' AND pid <> pg_backend_pid()" > /dev/null 2>&1
  sleep 0.3
done
[[ ${n:-1} == 0 ]] || { echo "   WRONG: tx: a session of a canceller is still in the server"; bad=1; }
one table table &
pt=$!
one rules rules &
pr=$!
one trand-1 1 600 &
p1=$!
one trand-2 2 600 &
p2=$!
wait $pt || bad=1
wait $pr || bad=1
wait $p1 || bad=1
wait $p2 || bad=1
# the scripted server: NAME MODE PORT, then the lines of the trace that it must have printed (patterns)
script() {
  local name=$1 mode=$2 port=$3
  shift 3
  perl "$dir/srv3.pl" "$port" "$mode" > "$out/tx.$name.trace" 2> "$out/tx.$name.err" &
  local srv=$!
  "$(dirname "$0")/waitport.sh" "$port" $srv || exit 1
  tmo 60 "$bin" script "$name" "$port" > "$out/tx.$name.log" 2>&1
  local s=$?
  gone "$srv"
  wait "$srv" 2> /dev/null
  local want=$#
  local got
  got=$(wc -l < "$out/tx.$name.trace" | tr -d ' ')
  local good=1
  [[ $s == 0 ]] || good=0
  if [[ $want != "-" ]]; then
    [[ $got == "$want" ]] || good=0
    local i=0
    for pat in "$@"; do
      i=$((i + 1))
      sed -n "${i}p" "$out/tx.$name.trace" | grep -Eq "$pat" || good=0
    done
  fi
  if [[ $good == 1 ]]; then echo "   tx script $name: ok ($got flights)"; else
    echo "   tx script $name: WRONG [exit $s, $got flights, wanted $want]"
    cat "$out/tx.$name.trace" "$out/tx.$name.log"
    bad=1
  fi
}
# the odd answers: srv4.pl, one connection after another
perl "$dir/srv4.pl" 5710 > "$out/tx.odd.trace" 2>&1 &
srv4=$!
"$(dirname "$0")/waitport.sh" 5710 $srv4 || exit 1
one odd odd 5710 || bad=1
one enc enc 5710 || bad=1
one n1 n1 || bad=1
gone "$srv4"
script kept-cut commit-cut 5708 'P\(BEGIN\) B E P\(SELECT 1\) B D E S$'
script kept-silent commit-silent 5709 'P\(BEGIN\) B E P\(SELECT 1\) B D E S$'
script lazy plain 5701 'flight t=([4-9][0-9][0-9]|[0-9]{4,}): P\(BEGIN\) B E P\(SELECT 1\) B D E S$' 'P\(COMMIT\) B D E S$'
script nothing plain 5702
script parsefail parsefail 5703 'P\(BEGIN\) B E P\(FAIL\) B D E S$' 'P\(COMMIT\) B D E S$'
script commit-rollback commit-rollback 5704 'P\(BEGIN\) B E P\(SELECT 1\) B D E S$' 'P\(COMMIT\) B D E S$'
script rollback-fails rollback-fails 5705 'P\(BEGIN\) B E P\(FAIL2\) B D E S$' 'P\(ROLLBACK\) B D E S$'
script commit-cut commit-cut 5706 'P\(BEGIN\) B E P\(SELECT 1\) B D E S$' 'P\(BEGIN\) B E P\(SELECT 1\) B D E S$'
script commit-silent commit-silent 5707 'P\(BEGIN\) B E P\(SELECT 1\) B D E S$' 'P\(BEGIN\) B E P\(SELECT 1\) B D E S$'
exit $bad
