#!/usr/bin/env bash
# A composite type that is altered between any two messages of the client (tests/compgate): tests/compgate.sh BINARY, inside tests/pg.sh. GATE_PORT (6175) and the next are the ports of tests/compgate/gate.pl.
# COMPGATE_PARTS: direct pooled wire. POOLED=0: not through PgBouncer. Exits 1 on a wrong case.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
source "$here/limit.sh"
bin=$1
D=$(mktemp -d)
G=${GATE_PORT:-6175}
psql -X -q -At -v ON_ERROR_STOP=1 -h 127.0.0.1 -p "$PGPORT" -U postgres -f "$here/compgate/types.sql" || exit 1
printf '"postgres" ""\n' > "$D/users"
{
  echo "[databases]"; echo "postgres = host=127.0.0.1 port=$PGPORT"
  echo "[pgbouncer]"; echo "listen_addr = 127.0.0.1"; echo "listen_port = $((PGPORT + 1000))"; echo "unix_socket_dir ="
  echo "auth_type = trust"; echo "auth_file = $D/users"; echo "pool_mode = transaction"; echo "default_pool_size = 2"; echo "max_prepared_statements = 100"
  echo "logfile = $D/pb.log"; echo "pidfile = $D/pb.pid"
} > "$D/pb.ini"
mkdir "$D/direct" "$D/pooled"
perl "$here/compgate/gate.pl" "$G" "$PGPORT" "$PGPORT" "$D/direct" &
g1=$!
perl "$here/compgate/gate.pl" $((G + 1)) $((PGPORT + 1000)) "$PGPORT" "$D/pooled" &
g2=$!
trap 'kill -9 $g1 $g2 2> /dev/null; [[ ! -f $D/pb.pid ]] || kill -9 "$(cat "$D/pb.pid")" 2> /dev/null; rm -rf "$D"' EXIT
"$here/waitport.sh" "$G" $g1 || exit 1
"$here/waitport.sh" $((G + 1)) $g2 || exit 1
red=0
run() { # GATE PLACE CACHE WAY KIND
  rm -f "$D/$2/acts"
  GATE=$1 COMPGATE_CACHE=$3 tmo 200 "$bin" "$4" "$5" | sed "s/^compgate: /compgate: $2 /"
  [[ ${PIPESTATUS[0]} == 0 ]] || red=1
  # (the other session has done most of what it was told: where it waits for the client it gives up)
  local n=24 done
  case $4 in batch | pipeline) n=$([[ $3 == 0 ]] && echo 38 || echo 25) ;; esac
  # (a quarter of the 14 for each place of main.clvr; what comes behind the end of the flight is not done)
  done=$(grep -c done "$D/$2/acts")
  [[ $4 == wire ]] || echo "compgate: $2 $4 $5, cache $3: $done alterations of $((14 * n))"
  [[ $4 == wire || $done -gt $((7 * n / 2)) ]] || { echo "WRONG compgate: $2 $4 $5: the types were hardly altered"; red=1; }
}
parts=${COMPGATE_PARTS:-direct wire pooled}
[[ ${POOLED:-1} != 0 ]] || parts=${parts/pooled/}
[[ $parts != *pooled* && $parts != *wire* ]] || {
  "${PGBOUNCER:-pgbouncer}" -q -d "$D/pb.ini" > /dev/null 2>&1
  for _ in $(seq 100); do pg_isready -q -h 127.0.0.1 -p $((PGPORT + 1000)) && break; sleep 0.1; done
}
for part in $parts; do
  case $part in
    direct)
      for cache in 32 0; do for way in one begin repeatable batch pipeline call; do run "$G" direct $cache $way plain; done; done
      for kind in nest list range; do run "$G" direct 0 one $kind; done ;;
    pooled)
      for way in one begin batch pipeline call; do run $((G + 1)) pooled 0 $way plain; done
      run $((G + 1)) pooled 32 one plain; run $((G + 1)) pooled 32 batch list ;;
    wire)
      for place in direct pooled; do
        rm -f "$D/$place/wire"
        run $([[ $place == direct ]] && echo "$G" || echo $((G + 1))) $place 32 wire plain
        sed "s/^/$place /" "$D/$place/wire" >> "$D/seen"
      done
      diff "$here/compgate/wire.expect" "$D/seen" > "$D/diff" || { echo "WRONG wire: the messages (<: due, >: seen)"; cat "$D/diff"; red=1; }
      echo "compgate: wire: $(grep -c . "$D/seen") flights" ;;
  esac
done
exit $red
