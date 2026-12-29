#!/usr/bin/env bash
# COPY FROM, and a COPY TO that inserts, against the table (tests/copycut): the connection cut after every byte to the server and to the client, the server's session ended behind each message and at many moments,
# a COPY of several messages cut in its middle and at each of its last bytes; and a commit that waits for a standby that does not exist, whose session is ended (directly, and behind
# PgBouncer, which says it in its own words) or whose client's limit strikes: the rows are stored then, and the failure must not say that they are not.
# tests/copycut.sh BINARY: runs inside tests/pg.sh. Ports: CUT_PORT the proxy, CUT_PORT + 1 the PgBouncer, CUT_PORT + 2 a proxy in front of it. Exits 1 on a wrong case.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bin=$1
here=$(dirname "$0")
out=$(dirname "$bin")
D=$(mktemp -d)
PB=
KILLER=
trap 'touch "$D/stop"; [[ -z $PB ]] || kill -9 "$PB" 2> /dev/null; wait $KILLER 2> /dev/null; rm -rf "$D"' EXIT
sql() { psql -X -q -At -v ON_ERROR_STOP=1 -h 127.0.0.1 -p "$PGPORT" -U postgres "$@"; }
sql << 'S' || exit 1
CREATE SEQUENCE runs;
CREATE TABLE cc (id int8, x int4); CREATE INDEX ON cc (id);
CREATE TABLE ck (k int4 PRIMARY KEY);
CREATE TABLE cd (id int8, x int4 REFERENCES ck DEFERRABLE INITIALLY DEFERRED); CREATE INDEX ON cd (id);
CREATE TABLE cl (id int8, t text); CREATE INDEX ON cl (id);
CREATE TABLE ct (id int8, x int4); CREATE INDEX ON ct (id);
CREATE FUNCTION tell() RETURNS trigger LANGUAGE plpgsql AS 'BEGIN RAISE NOTICE ''row %'', NEW.x; RETURN NEW; END';
CREATE TRIGGER tell BEFORE INSERT ON ct FOR EACH ROW EXECUTE FUNCTION tell();
S
cut=${CUT_PORT:-6130}
export CPG_CUTPORT=$cut
CUT_TAGS=$D/tags perl "$here/kill/cut.pl" "$cut" "$PGPORT" &
cutter=$!
"$here/waitport.sh" "$cut" $cutter || exit 1
bad=0
run() { # NAME ARGS..
  local name=$1; shift
  tmo 400 "$bin" "$@" > "$out/copycut.$name.log" 2>&1 || { bad=1; echo "   copycut $name: FAILED"; cat "$out/copycut.$name.log"; return; }
  echo "   copycut $name: $(tail -1 "$out/copycut.$name.log")"
}
# to the server: at most 57 (BEGIN in the flight) + 80 + 40 of data + 10 + 70 of COMMIT; to the client: the answers, with 3 notices of the trigger; behind the last byte the case is whole
# the letters of the server's messages under a name of the proxy, in one word; how often is TEXT in it?
seen() { awk -v n="$1" '$2 == n { printf "%s", $3 }' "$D/tags" | grep -o "$2" | wc -l | tr -d ' '; }
run whole whole
# of the case whole, whose sessions are all named -0
n=$(seen -0 GCEZ)
[[ $n == 2 ]] || { echo "   WRONG: copycut: the error of the deferred constraint came $n times behind COPY 3, wanted 2"; bad=1; }
run c2s cut c 0 ${CC_C2S:-330}
run s2c cut s 0 ${CC_S2C:-420}
run message cut m 1 ${CC_MSG:-16}
run moment cut n 0 ${CC_MOM:-40}
run big big c
# typed rows: at most 40 of BEGIN + 130 + 92 of data + 10 + 70 of COMMIT to the server
if [[ ${CC_TYPED:-1} == 1 ]]; then
  run rows-c2s cut c 0 350 typed
  run rows-s2c cut s 0 ${CC_S2C:-420} typed
  run rows-message cut m 1 ${CC_MSG:-16} typed
  run rows-moment cut n 0 ${CC_MOM:-40} typed
  run rows-big bigrows c
fi
# COPY TO: at most 57 of BEGIN + 190 + 5 + 70 of COMMIT to the server; to the client the answers and three pieces
if [[ ${CC_READS:-1} == 1 ]]; then
  run reads-c2s cut c 0 ${CC_C2S:-330} reads
  run reads-s2c cut s 0 ${CC_RS2C:-260} reads
  run reads-message cut m 1 ${CC_MSG:-16} reads
  run reads-moment cut n 0 ${CC_MOM:-40} reads
fi
run held held c
"$here/gone.sh" "$cutter" || { echo "   WRONG: the proxy is still there"; bad=1; }

# ---- the end after the commit
sql -c "ALTER SYSTEM SET synchronous_commit = local" -c "ALTER SYSTEM SET synchronous_standby_names = 'nobody'" -c "SELECT pg_reload_conf()" > /dev/null || exit 1
for _ in $(seq 200); do [[ $(sql -c "SHOW synchronous_standby_names") == nobody && $(sql -c "SHOW synchronous_commit") == local ]] && break; sleep 0.05; done
printf '"postgres" ""\n' > "$D/users"
{
  echo "[databases]"; echo "postgres = host=127.0.0.1 port=$PGPORT"
  echo "[pgbouncer]"; echo "listen_addr = 127.0.0.1"; echo "listen_port = $((cut + 1))"; echo "unix_socket_dir ="
  echo "auth_type = trust"; echo "auth_file = $D/users"; echo "pool_mode = session"; echo "default_pool_size = 4"; echo "server_login_retry = 0.1"
  echo "logfile = $D/pb.log"
} > "$D/pb.ini"
"${PGBOUNCER:-pgbouncer}" -q "$D/pb.ini" > /dev/null 2>&1 &
PB=$!
"$here/waitport.sh" $((cut + 1)) $PB || exit 1
# ends every session whose commit waits; each one ended is a line
( while [[ ! -e $D/stop ]]; do sql -c "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE wait_event = 'SyncRep'" >> "$D/ended" 2> /dev/null; sleep 0.05; done ) &
KILLER=$!
run silent silent "$PGPORT" 8
CUT_TAGS=$D/tags perl "$here/kill/cut.pl" $((cut + 2)) $((cut + 1)) &
second=$!
"$here/waitport.sh" $((cut + 2)) $second || exit 1
run fatal fatal $((cut + 2)) 8
# behind "COPY 3" and the warning about the wait (N)
n=$(seen -1 GCNE)
[[ $n == 8 ]] || { echo "   WRONG: copycut: the FATAL came $n times behind COPY 3, wanted 8: $(awk '$2 == "-1" { printf "%s", $3 }' "$D/tags")"; bad=1; }
"$here/gone.sh" "$second" || { echo "   WRONG: the second proxy is still there"; bad=1; }
touch "$D/stop"; wait $KILLER 2> /dev/null; KILLER=
ended=$(grep -c '^t$' "$D/ended")
echo "   copycut: $ended sessions were ended while their commit waited"
[[ $ended -ge 16 ]] || { echo "   WRONG: copycut: 16 sessions should have been ended so"; bad=1; }
run limit limit 4
"$here/gone.sh" "$PB" || { echo "   WRONG: PgBouncer is still there"; bad=1; }
PB=
exit $bad
