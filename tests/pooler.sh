#!/usr/bin/env bash
# The statement cache and transactions behind a real PgBouncer: tests/pooler.sh BINARY, inside tests/pg.sh (PostgreSQL on $PGPORT with
# the role `app`, password `correct horse`). PgBouncer (1.24.1 or 1.26.2) in front, a server pool of 2 and 4 clients at a time, so that sessions change hands
# between transactions. (1.26 announces how it keeps statements, 1.24 does not: the client then turns its cache off, or meets a 26000, and the suite expects the one that belongs to what was announced.) Pool modes: transaction with max_prepared_statements at its default and at 0, and session; the cache on (1, 2, 256) and off.
# Checks: the answers; no INSERT is doubled or lost (the table against what each client counted); the failures that the clients saw (26000 is what the
# cache can meet when the pooler does not track the statements); the logins by SCRAM and by trust; DDL, DISCARD ALL and DEALLOCATE ALL; the sessions
# behind the pooler killed, and the pooler killed and started again. Prints what the pooler announces. Exits 1 if anything is wrong.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bin=$1
dir=$(dirname "$0")/pooler
out=$(dirname "$bin")
D=$(mktemp -d)
bad=0
PB=
pbs=()
# every PgBouncer is gone, proven, before the directory goes and the suite ends (a pooler or a session left over could make the next suite pass or fail for the wrong reason)
trap 'for p in "${pbs[@]}" $PB; do kill -9 "$p" 2> /dev/null; done; sleep 0.3; left=0; for p in "${pbs[@]}" $PB; do kill -0 "$p" 2> /dev/null && { echo "   WRONG: PgBouncer $p is still there"; left=1; }; done; rm -rf "$D"; [[ $left == 0 ]] || exit 1' EXIT
pg() { psql -X -q -v ON_ERROR_STOP=1 -h 127.0.0.1 -p "$PGPORT" -U postgres -d postgres "$@"; }
# the rows that the tables hold (a count that cannot be read counts as 1)
rowsin() { local n=0 t v; for t in "$@"; do v=$(pg -At -c "SELECT count(*) FROM $t" 2> /dev/null) || v=1; n=$((n + ${v:-1})); done; echo $n; }
# empty TABLE..: truncates, and looks at the result; a statement that a session killed by something else made fail is made again; WRONG when the tables are not empty after ten tries
empty() {
  local i
  for i in 1 2 3 4 5 6 7 8 9 10; do
    pg -c "TRUNCATE $(IFS=,; echo "$*")" > /dev/null 2>&1
    [[ $(rowsin "$@") == 0 ]] && return 0
    sleep 0.3
  done
  echo "   WRONG: pooler: the tables $* could not be emptied"
  bad=1
  return 1
}
# the tables of mix: empty, the counter at 0
resetmix() {
  local i v
  for i in 1 2 3 4 5 6 7 8 9 10; do
    pg -c "TRUNCATE pins, pins2; UPDATE pcount SET n = 0" > /dev/null 2>&1
    v=$(pg -At -c "SELECT (SELECT count(*) FROM pins) + (SELECT count(*) FROM pins2) + (SELECT coalesce(sum(n), 0) FROM pcount)" 2> /dev/null)
    [[ $v == 0 ]] && return 0
    sleep 0.3
  done
  echo "   WRONG: pooler: pins, pins2 and pcount could not be reset"
  bad=1
  return 1
}
# a background loop that ends by itself: it stops when the file STOP is there (the caller writes it and waits), so that no psql of it outlives it and ends a session of the next case
pg > /dev/null << 'SQL'
CREATE TABLE pins (c int8, n int8); CREATE TABLE pins2 (c int8, n int8); CREATE TABLE pcount (c int8 PRIMARY KEY, n int8);
INSERT INTO pcount SELECT g, 0 FROM generate_series(1, 4) g;
CREATE TABLE kt (id int8); CREATE TABLE dt (a int8); INSERT INTO dt VALUES (7);
SQL
printf '"postgres" ""\n"app" "correct horse"\n' > "$D/users"
# NAME PORT MODE AUTH [max_prepared_statements]: starts a PgBouncer, prints nothing
startpb() {
  local name=$1 port=$2 mode=$3 auth=$4 maxp=${5:-}
  {
    echo "[databases]"; echo "postgres = host=127.0.0.1 port=$PGPORT"
    echo "[pgbouncer]"; echo "listen_addr = 127.0.0.1"; echo "listen_port = $port"; echo "unix_socket_dir ="
    echo "admin_users = postgres"; echo "auth_type = $auth"; echo "auth_file = $D/users"; echo "pool_mode = $mode"; echo "default_pool_size = 2"; echo "max_client_conn = 100"
    echo "logfile = $D/$name.log"; echo "pidfile = $D/$name.pid"
    # a RECONNECT of the console (mix, 6502) that meets a server login ends it, and PgBouncer takes that for a failed login: with the default it opens no server connection for 15 s, and
    # every client meets its own limit of 5 s, for as long as the RECONNECTs go on
    echo "server_login_retry = 0.1"
    [[ -n $maxp ]] && echo "max_prepared_statements = $maxp"
  } > "$D/$name.ini"
  "${PGBOUNCER:-pgbouncer}" -q -d "$D/$name.ini" > /dev/null 2>&1
  for _ in $(seq 100); do pg_isready -q -h 127.0.0.1 -p "$port" && break; sleep 0.1; done
  [[ -f $D/$name.pid ]] && pbs+=("$(cat "$D/$name.pid")")
}
startpb tx200 6501 transaction trust
startpb tx0 6502 transaction trust 0
startpb sess 6503 session trust
startpb scram 6504 transaction scram-sha-256
echo "   pooler: $("${PGBOUNCER:-pgbouncer}" --version 2>&1 | head -1)"
for n in 6501 6502 6503; do
  echo "   what PgBouncer announces on $n: $(perl "$dir/params.pl" $n | grep -i 'pgbouncer\.\|^server_version' | tr '\n' ' ')[the pgbouncer.* lines: none if empty]"
done
# does it say on 6502 that it keeps no statements? Then the client's cache is off there whatever was asked: no 26000 may come, and no call may fail
none=$(perl "$dir/params.pl" 6502 | grep -c '^pgbouncer.max_prepared_statements=0$')
# the cache itself: how many named statements the server holds after a text was used four times in a transaction. PORT CACHE WANTED (0: none, 1: some)
named() {
  local l
  l=$(timeout 30 "$bin" named "$1" "$2" 2>&1 | tail -1)
  echo "   port $1, cache $2: $l"
  if [[ $3 == 0 ]]; then [[ $l == "named statements at the server: 0" ]]; else [[ $l =~ ^named\ statements\ at\ the\ server:\ [1-9] ]]; fi || { echo "   WRONG: port $1, cache $2: $([[ $3 == 0 ]] && echo 'the cache is not off' || echo 'the cache is not on')"; bad=1; }
}
named 6501 0 0
named 6501 256 1
named 6502 256 $((none == 0))
named 6503 256 1
# the logins
for want in "6504 app correct\ horse" "6501 postgres" "6504 postgres"; do :; done
timeout 30 "$bin" login 6504 0 app "correct horse" > "$out/pooler.login1.log" 2>&1 && echo "   login through PgBouncer by SCRAM: ok" || { echo "   login SCRAM: WRONG"; tail -2 "$out/pooler.login1.log"; bad=1; }
timeout 30 "$bin" login 6501 0 postgres "" > "$out/pooler.login2.log" 2>&1 && echo "   login through PgBouncer by trust: ok" || { echo "   login trust: WRONG"; tail -2 "$out/pooler.login2.log"; bad=1; }
timeout 30 "$bin" login 6504 256 app "correct horse" > "$out/pooler.login3.log" 2>&1 && echo "   login by SCRAM with the cache on: ok" || { echo "   login SCRAM cache: WRONG"; bad=1; }
# the clients: 4 at a time against a pool of 2
# the number that sed finds in a line. A client's line is first matched whole against the form of its summary (MISSING, in mix): a client that printed no
# summary line must not count as "0 failed". numof_opt is for the fields that only some programs print.
MISSING=0
numof() { local v; v=$(sed -n "$1" <<< "$2"); echo "${v:-0}"; }
numof_opt() { local v; v=$(sed -n "$1" <<< "$2"); echo "${v:-0}"; }
mix() { # PORT CACHE ROUNDS NAME [MODE]: prints the totals, sets bad
  local port=$1 cache=$2 rounds=$3 name=$4 mode=${5:-mix}
  MISSING=0
  resetmix
  local pids=() i rc= stop="$out/pooler.reconnect.stop"
  rm -f "$stop"
  # behind a pooler that does not track statements the server session must really change hands between transactions, or the 26000 never comes (on a fast
  # machine a client keeps its server connection): the console renews the server connections all the time
  if [[ $port == 6502 ]]; then
    ( while [[ ! -e $stop ]]; do psql -X -q -h 127.0.0.1 -p 6502 -U postgres -d pgbouncer -c "RECONNECT" > /dev/null 2>&1; sleep 0.03; done ) &
    rc=$!
  fi
  for i in 1 2 3 4; do tmo 100 "$bin" "$mode" "$port" "$cache" "$i" "$rounds" > "$out/pooler.$name.$i.log" 2>&1 & pids+=($!); done
  local st=0
  for p in "${pids[@]}"; do wait "$p" || st=1; done
  [[ -n $rc ]] && { : > "$stop"; wait $rc 2> /dev/null; }
  local failed=0 f26=0 wrong=0 reps=0 recon=0 pend=0 spec=()
  for i in 1 2 3 4; do
    local l
    l=$(tail -1 "$out/pooler.$name.$i.log")
    # the line must be the client's own summary, whole
    [[ $l =~ ^client\ [0-9]+:\ [0-9]+\ calls,\ [0-9]+\ wrong,\ [0-9]+\ failed\ \([0-9]+\ of\ them\ 26000\),\ [0-9]+\ inserts,\ [0-9]+\ transactions,\ [0-9]+\ repeats ]] || { MISSING=1; echo "   WRONG: client $i of $name printed no summary line: ${l:0:100}"; }
    failed=$((failed + $(numof 's/.* \([0-9]*\) failed.*/\1/p' "$l")))
    f26=$((f26 + $(numof 's/.*(\([0-9]*\) of them 26000).*/\1/p' "$l")))
    spec+=("$i:$(numof 's/.*, \([0-9]*\) inserts.*/\1/p' "$l"):$(numof 's/.*, \([0-9]*\) transactions.*/\1/p' "$l")")
    reps=$((reps + $(numof 's/.*, \([0-9]*\) repeats.*/\1/p' "$l")))
    recon=$((recon + $(numof_opt 's/.*, \([0-9]*\) reconnects.*/\1/p' "$l")))
    pend=$((pend + $(numof_opt 's/.*, \([0-9]*\) ended by the pooler.*/\1/p' "$l")))
  done
  # on port 6502 the console sends RECONNECT every 30 ms, and PgBouncer ends the session of a client whose server login it meets (FATAL 08P01, server_login_retry): the calls that it ended and the closed ones behind it
  # are no fault there, counted apart and printed; on every other port they are failures like the rest
  # the bound: the console renews the server connections 33 times a second, and a run of 640 calls has had 0 to 29 calls ended by it (more when the machine is busy with other suites); above 60 something else is wrong (a client that sends a message that the server refuses ended 199 of 600), and the run is red
  if [[ $port == 6502 ]]; then [[ $pend -le 60 ]] || { echo "   WRONG: $name: $pend calls ended by the pooler on port 6502 (at most 60 are due)"; st=1; }; failed=$((failed - pend)); else [[ $pend == 0 ]] || { echo "   WRONG: $name: $pend calls ended by the pooler on port $port, where nothing renews the server connections"; st=1; }; fi
  [[ $MISSING == 0 ]] || { st=1; echo "   WRONG: $name: a client's summary line is missing or not of the expected form"; }
  timeout 30 "$bin" final 0 0 "${spec[@]}" > "$out/pooler.$name.final.log" 2>&1 || { st=1; cat "$out/pooler.$name.final.log"; }
  echo "   $name: 4 clients x $rounds rounds, $failed failed calls ($f26 of them 26000), $pend ended by the pooler (6502 only: not counted as failed), $reps repeats hid a 0A000 or 26000, $recon connections lost, the table agrees with the clients: $([[ $st == 0 ]] && echo yes || echo NO)"
  FAILED_LAST=$failed
  F26_LAST=$f26
  [[ $st == 0 ]] || bad=1
}
FAILED_LAST=0
F26_LAST=0
for c in 0 1 2 256; do
  mix 6501 $c 40 "transaction-default-cache$c"
  [[ $FAILED_LAST == 0 ]] || { echo "   WRONG: calls failed behind a pooler that tracks prepared statements"; bad=1; }
done
for c in 0 256; do
  mix 6502 $c 40 "transaction-max0-cache$c"
  [[ $c != 0 || $FAILED_LAST == 0 ]] || { echo "   WRONG: calls failed without a cache"; bad=1; }
  # with max_prepared_statements = 0 and the cache on a 26000 must really come, or the run proves nothing about that setting; unless the pooler has said so: then none may come
  [[ $c == 0 || $none == 0 || $F26_LAST == 0 && $FAILED_LAST == 0 ]] || { echo "   WRONG: calls failed ($F26_LAST of them with 26000) although the pooler had said that it keeps no statements"; bad=1; }
  [[ $c == 0 || $none == 1 || $F26_LAST -gt 0 ]] || { echo "   WRONG: no 26000 was met with max_prepared_statements = 0 and the cache on: the setting was not tested"; bad=1; }
done
mix 6503 2 40 "session-cache2"
[[ $FAILED_LAST == 0 ]] || { echo "   WRONG: calls failed in session mode"; bad=1; }
# batches and pipelines through the pooler: the answers are right, no INSERT doubled or lost, nothing fails where the pooler tracks statements
for spec in "6501 0" "6501 4" "6501 256" "6502 0" "6502 256" "6503 2"; do
  set -- $spec
  mix "$1" "$2" 30 "series-$1-cache$2" series
  [[ $FAILED_LAST == 0 || $1 == 6502 && $2 != 0 && $none == 0 ]] || { echo "   WRONG: series failed where the pooler tracks statements or there is no cache"; bad=1; }
done
# hundreds of short transactions (COMMIT and ROLLBACK are never entries): nothing but a cached statement inside a transaction may fail, no connection is lost
for spec in "6501 256" "6502 0" "6502 256" "6503 2"; do
  set -- $spec
  mix "$1" "$2" 150 "txheavy-$1-cache$2" txheavy
  [[ $1 != 6502 || $2 == 0 || $none == 1 || $F26_LAST -gt 0 ]] || { echo "   WRONG: no 26000 was met in the transaction-heavy run with max_prepared_statements = 0"; bad=1; }
  [[ $FAILED_LAST == 0 || $1 == 6502 && $2 != 0 && $none == 0 ]] || { echo "   WRONG: transactions failed where the pooler tracks statements or there is no cache"; bad=1; }
done
# DDL, DISCARD ALL, DEALLOCATE ALL
for spec in "6501 4" "6502 4" "6503 4" "6502 0"; do
  set -- $spec
  pg -c "DROP TABLE IF EXISTS dt; CREATE TABLE dt (a int8); INSERT INTO dt VALUES (7)" > /dev/null
  timeout 30 "$bin" ddl "$1" "$2" > "$out/pooler.ddl.$1.$2.log" 2>&1
  s=$?
  echo "   $(tail -1 "$out/pooler.ddl.$1.$2.log") [exit $s]"
  # after DISCARD ALL and DEALLOCATE ALL everything must work, and so must the new shape after a DDL that changes the result's type: the repeat
  # parses a text of its own (a line comment after it), so that PgBouncer, which keeps a statement by its text, cannot find the stale one
  if [[ $s != 0 ]]; then bad=1; fi
  if [[ $2 != 0 ]] && ! grep -q 'ddl: true' "$out/pooler.ddl.$1.$2.log"; then echo "   WRONG: the new shape was not read"; bad=1; fi
  if [[ $2 != 0 ]] && ! grep -q 'then 0 of 3 more fail' "$out/pooler.ddl.$1.$2.log"; then echo "   WRONG: the calls after the repair fail"; bad=1; fi
done
# a statement used only in transactions after a DDL, a client that logs in after it, two DDLs in a row, prepare() of a new client
for spec in "6501 4" "6501 256" "6503 4"; do
  set -- $spec
  timeout 60 "$bin" ddltx "$1" "$2" > "$out/pooler.ddltx.$1.$2.log" 2>&1
  s=$?
  echo "   $(tail -1 "$out/pooler.ddltx.$1.$2.log") [exit $s]"
  [[ $s == 0 ]] || bad=1
done
# a column changes its type under a cached INSERT with a parameter of open type: the value is stored changed, no error (psql's PREPARE does the same).
# The cases of the README: nothing done; the type named in the SQL; DISCARD ALL (it reaches one server connection of the pooler); RECONNECT on the console
# PLANT_SV=cast or reconnect takes the remedy out of that case (the case must then be red)
for v in plain cast discard reconnect; do
  kind=plain; [[ $v == cast && ${PLANT_SV:-} != cast ]] && kind=cast
  # every case starts clean: the pooler's server connections are renewed, and the table has a name of its own
  psql -X -q -h 127.0.0.1 -p 6501 -U postgres -d pgbouncer -c "RECONNECT" > /dev/null 2>&1 || echo "   RECONNECT on the console: refused"
  sleep 1
  timeout 60 "$bin" sv1 6501 4 $kind $v > "$out/pooler.sv1.$v.log" 2>&1
  pg -c "ALTER TABLE sv_$v ALTER f TYPE float8" > /dev/null
  [[ $v == discard ]] && psql -X -q -h 127.0.0.1 -p 6501 -U postgres -d postgres -c "DISCARD ALL" > /dev/null 2>&1
  if [[ $v == reconnect && ${PLANT_SV:-} != reconnect ]]; then
    psql -X -q -h 127.0.0.1 -p 6501 -U postgres -d pgbouncer -c "RECONNECT" > /dev/null 2>&1 || echo "   RECONNECT on the console: refused"
    sleep 1
  fi
  timeout 60 "$bin" sv2 6501 4 $kind $v > "$out/pooler.sv2.$v.log" 2>&1
  r=$(sed -n 's/.*right value in \([0-9]*\) of 24.*/\1/p' "$out/pooler.sv2.$v.log")
  echo "   changed column type under a cached INSERT, $v: $(tail -1 "$out/pooler.sv2.$v.log")"
  case $v in
    plain) [[ -n $r && $r -lt 24 ]] || { echo "   WRONG: the plain case stored the right value (the documented hazard did not show)"; bad=1; } ;;
    cast) [[ $r == 24 ]] || { echo "   WRONG: the type named in the SQL did not give the right value"; bad=1; } ;;
    reconnect) [[ $r == 24 ]] || { echo "   WRONG: RECONNECT did not give the right value"; bad=1; } ;;
  esac
done
# a parameter type that changes under a cached statement, for old and new clients, in transactions and outside
for spec in "6501 4" "6501 256" "6503 4"; do
  set -- $spec
  timeout 60 "$bin" ddlp "$1" "$2" > "$out/pooler.ddlp.$1.$2.log" 2>&1
  s=$?
  echo "   $(tail -1 "$out/pooler.ddlp.$1.$2.log") [exit $s]"
  [[ $s == 0 ]] || bad=1
done
# the sessions behind the pooler killed, and the pooler killed and started again
killer() { # SECONDS STOP
  local end=$((SECONDS + $1))
  while (( SECONDS < end )) && [[ ! -e $2 ]]; do
    pg -At -c "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE backend_type = 'client backend' AND application_name <> 'chk' AND pid <> pg_backend_pid() AND datname = 'postgres'" > /dev/null 2>&1
    sleep 0.03
  done
}
for spec in "6501 256" "6502 0" "6503 2"; do
  set -- $spec
  empty kt
  stop="$out/pooler.killer.stop"; rm -f "$stop"
  killer 7 "$stop" &
  k=$!
  tmo 100 "$bin" killed "$1" "$2" 300 > "$out/pooler.killed.$1.$2.log" 2>&1
  s=$?
  : > "$stop"; wait $k 2> /dev/null
  echo "   sessions killed behind port $1, cache $2: $(tail -1 "$out/pooler.killed.$1.$2.log") [exit $s]"
  [[ $s == 0 ]] || bad=1
done
# the client side cut: PgBouncer's console drops every client and server connection of the database (KILL, then RESUME: a killed database takes no new client until then) every 40 ms; the rounds of `killed` are transaction(), exec(), a batch, a pipeline, a script and a batch with a large statement: nothing is hidden (a row behind a failure with mayHaveRun false), no success with rows missing
clientcut() { # SECONDS PORT STOP
  local end=$((SECONDS + $1))
  while (( SECONDS < end )) && [[ ! -e $3 ]]; do
    psql -X -q -h 127.0.0.1 -p "$2" -U postgres -d pgbouncer -c 'KILL postgres' -c 'RESUME postgres' > /dev/null 2>&1
    sleep 0.04
  done
}
for spec in "6501 256" "6502 0" "6503 2"; do
  set -- $spec
  empty kt
  stop="$out/pooler.cut.stop"; rm -f "$stop"
  clientcut 25 "$1" "$stop" &
  k=$!
  tmo 100 "$bin" killed "$1" "$2" 3000 > "$out/pooler.cut.$1.$2.log" 2>&1
  s=$?
  : > "$stop"; wait $k 2> /dev/null
  echo "   client side cut behind port $1, cache $2: $(tail -1 "$out/pooler.cut.$1.$2.log") [exit $s]"
  [[ $s == 0 ]] || bad=1
done
# the pooler itself killed and started again, twice
empty kt
( for _ in 1 2; do sleep 1.5; kill -9 "$(cat "$D/tx200.pid")" 2> /dev/null; sleep 0.3; "${PGBOUNCER:-pgbouncer}" -q -d "$D/tx200.ini" > /dev/null 2>&1; done ) &
k=$!
tmo 100 "$bin" killed 6501 256 300 > "$out/pooler.killed.pb.log" 2>&1
s=$?
wait $k 2> /dev/null
echo "   PgBouncer killed and started again, twice: $(tail -1 "$out/pooler.killed.pb.log") [exit $s]"
[[ $s == 0 ]] || bad=1
exit $bad
