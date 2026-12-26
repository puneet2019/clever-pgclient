#!/usr/bin/env bash
# random walks over the whole API, not one series with one way out. tests/serieswk.sh BINARY ROUNDS SEED.. inside tests/pg.sh.
# Modes: 0 direct, x (px.pl: the K-th BEGIN fails), w (px.pl: the connection ends while a rest waits and answers are in the buffer), c and s (tests/kill/cut.pl: cut to the server, to the client), n (the session killed).
# SILENT, HIDDEN, RETRY, EMPTY, STUCK and SLOW must be 0. OTHER only counts exits that met an unseen Busy or Config failure with nothing kept: it is not a defect .
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bin=$1; rounds=$2; shift 2
dir=$(dirname "$0")
out=$(dirname "$bin")
bad=0
px=$((PGPORT + 300)); cp=$((PGPORT + 301))
perl "$dir/seriesdc/px.pl" $px "$PGPORT" > /dev/null 2>&1 &
a=$!
perl "$dir/kill/cut.pl" $cp "$PGPORT" > /dev/null 2>&1 &
c=$!
"$dir/waitport.sh" $px $a || exit 1
"$dir/waitport.sh" $cp $c || exit 1
# WK_POOL=1: a PgBouncer in session mode in front of the server (mode b): the sessions that are gone are really gone (server_idle_timeout 1 s), the statement cache and the walker see a pooler
modes=${WK_MODES:-"0 x w c s n"}
pb=0
if [[ -n ${WK_POOL:-} ]]; then
  pbd=$(mktemp -d)
  printf '"postgres" ""\n' > "$pbd/users"
  { echo "[databases]"; echo "postgres = host=127.0.0.1 port=$PGPORT"
    echo "[pgbouncer]"; echo "listen_addr = 127.0.0.1"; echo "listen_port = $((PGPORT + 302))"; echo "unix_socket_dir ="
    echo "auth_type = trust"; echo "auth_file = $pbd/users"; echo "pool_mode = session"; echo "default_pool_size = 20"; echo "max_client_conn = 100"
    echo "server_idle_timeout = 1"; echo "logfile = $pbd/pb.log"; echo "pidfile = $pbd/pb.pid"; } > "$pbd/pb.ini"
  pgbouncer -q -d "$pbd/pb.ini" > /dev/null 2>&1
  "$dir/waitport.sh" $((PGPORT + 302))   # (PgBouncer is a daemon, not our child: no PID, the pid file is read after it)
  pb=$(cat "$pbd/pb.pid")
  modes="b"
fi
t0=$SECONDS
for s in "$@"; do
  for m in $modes; do
    case $m in x|w) q=$px ;; b) q=$((PGPORT + 302)) ;; *) q=$cp ;; esac
    tmo ${WK_LIMIT:-2400} "$bin" $s $rounds $q $m > "$out/serieswk.$s.$m.log" 2>&1 < /dev/null
    rc=$?
    [[ $rc != 124 && $rc != 137 ]] || echo "   serieswk mode $m: seed $s STOPPED by its limit at $(grep -a '^progress' "$out/serieswk.$s.$m.log" | tail -1) (of $rounds rounds)"
    echo "   serieswk mode $m: $(grep -a '^seed' "$out/serieswk.$s.$m.log" | cut -c1-260)"
    grep -aq '^seed' "$out/serieswk.$s.$m.log" || { echo "   serieswk mode $m: NO SUMMARY (exit $rc); its last lines: $(tail -3 "$out/serieswk.$s.$m.log" | tr '\n' '|' | cut -c1-500)"; bad=1; }
    grep -a '^SILENT\|^OTHER\|^HIDDEN\|^RETRY\|^EMPTY\|^STUCK\|^SLOW' "$out/serieswk.$s.$m.log" | head -3 | cut -c1-900 | sed 's/^/   /'
    [[ $rc == 0 ]] || bad=1
    grep -aq "SILENT 0 HIDDEN 0 RETRY 0 EMPTY 0 STUCK 0 SLOW 0 OTHER " "$out/serieswk.$s.$m.log" || bad=1   # the program exits 0 whatever it found: the counts decide
  done
done
echo "   serieswk: $# seeds, $rounds rounds for each mode, $((SECONDS - t0)) s"
[[ $pb == 0 ]] || { kill "$pb" 2> /dev/null; rm -rf "$pbd"; }
"$dir/gone.sh" "$a" || bad=1
"$dir/gone.sh" "$c" || bad=1
[[ $bad == 0 ]] || exit 1
