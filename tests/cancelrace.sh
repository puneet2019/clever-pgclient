#!/usr/bin/env bash
# The race of the handle, exact by the number of the call (tests/cancelrace/main.clvr), inside tests/pg.sh: tests/cancelrace.sh [gap]. The program reads what is internal (the number of the call that a request was sent to, the number of B), so it is built into a copy of the
# package, as tests/cancelkey.sh builds its program. Without an argument: CANCELRACE_ROUNDS rounds (3,000) over 8 clients side by side, direct (in and out of a transaction block) and behind PgBouncer 1.24.1 (transaction mode in and out of a
# block, session mode; a pool as big as the number of clients, so that no client waits for another's server connection). A hit is a B that was cancelled while no request with B's number was sent: no clock, no margin, no allowance, zero is the only
# result. With `gap`: the copy has a delay of 4 ms planted in PgCancel.cancel between the first look at the running call and the count of `begun` (the gap in which a request that was entered while A ran can be held up until A has ended and B has passed
# the gate), 4 clients side by side direct: with the numbers of the calls 0 hits, without them about one round in four.
set -euo pipefail
export CLEVER_ENGINE=${CLEVER_ENGINE:-lean}
mode=${1:-all}
cd "$(dirname "$0")/.."
here=$PWD
if [[ -e /deps ]]; then deps=/deps; else deps=$(readlink -f ../deps); fi
D=$(mktemp -d)
pb=$(mktemp -d)
trap 'for f in "$pb"/*.pid; do kill -9 "$(cat "$f" 2> /dev/null)" 2> /dev/null || true; done; rm -rf "$D" "$pb"' EXIT
mkdir -p "$D/pkg"
tar -C "$here" --exclude=./out -cf - . | tar -C "$D/pkg" -xf -
ln -s "$deps" "$D/deps"
cd "$D/pkg"
if [[ $mode == gap ]]; then
  perl -e '$f = "src/cancel.clvr"; open(F, "<", $f) or exit 1; local $/; $s = <F>; close F; $n = () = $s =~ /  pc\.begun\.fetchAdd\(1u64\)\n/g; exit 1 unless $n == 2; $s =~ s/  pc\.begun\.fetchAdd\(1u64\)\n/  plantSpin(clock, 4000u64)\n  pc.begun.fetchAdd(1u64)\n/g; $s .= "\ninternal fun plantSpin(clock: &mut Clock, us: U64) {\n  val t0 = clock.now()\n  for (k in 0u64 until 4000000000u64) { if (clock.now() - t0 >= us * 1000u64) { break } }\n}\n"; open(F, ">", $f) or exit 1; print F $s; close F' \
    || { echo "   WRONG: cancelrace: the delay could not be planted (the text of the handle is not what the copy expects)"; exit 1; }
fi
tests/asyncmain.sh tests/cancelrace/main.clvr src/cancelrace.clvr
cat > clever.toml << TOML
[package]
name = "pgclient"

[deps]
pgwire = { path = "$deps/pgwire", caps = [] }
sasl = { path = "$deps/sasl", caps = [] }
kdf = { path = "$deps/kdf", caps = [] }

[[bin]]
name = "cancelrace"
entry = "src/cancelrace.clvr"
TOML
clever build --no-lock -o "$D/out" > "$D/build.log" 2>&1 || { cat "$D/build.log"; exit 1; }
bin=$D/out/cancelrace
bad=0
startpb() { # NAME PORT MODE
  { echo "[databases]"; echo "postgres = host=127.0.0.1 port=$PGPORT"; echo "[pgbouncer]"; echo "listen_addr = 127.0.0.1"; echo "listen_port = $2"; echo "unix_socket_dir ="
    echo "auth_type = trust"; echo "auth_file = $pb/users"; echo "pool_mode = $3"; echo "default_pool_size = 8"; echo "reserve_pool_size = 0"; echo "max_client_conn = 100"
    echo "logfile = $pb/$1.log"; echo "pidfile = $pb/$1.pid"; } > "$pb/$1.ini"
  "${PGBOUNCER:-pgbouncer}" -q -d "$pb/$1.ini" > /dev/null 2>&1
  for _ in $(seq 100); do pg_isready -q -h 127.0.0.1 -p "$2" && break; sleep 0.1; done
}
run() { # NAME INTX RACEPORT(0 direct) CLIENTS ROUNDS: the clients side by side; adds to $bad
  local name=$1 intx=$2 rport=$3 clients=$4 rounds=$5 c pids=() n hit cs
  for c in $(seq $clients); do
    if [[ $rport == 0 ]]; then
      timeout 300 "$bin" $rounds $intx "$name,tx=$intx,client=$c" > "$D/race.$name.$intx.$c.log" 2>&1 < /dev/null &
    else
      RACEPORT=$rport timeout 300 "$bin" $rounds $intx "$name,tx=$intx,client=$c" > "$D/race.$name.$intx.$c.log" 2>&1 < /dev/null &
    fi
    pids+=($!)
  done
  for c in "${pids[@]}"; do wait $c || bad=1; done
  grep -a '^cancelrace' "$D/race.$name.$intx.1.log" | sed 's/^/   /'
  n=$(cat "$D"/race.$name.$intx.*.log | grep -ac '^cancelrace .*: ok$')
  hit=$(cat "$D"/race.$name.$intx.*.log | grep -a '^cancelrace' | sed 's/.*B hit by a request that was not for it \([0-9]*\) .*/\1/' | awk '{ s += $1 } END { print s + 0 }')
  cs=$(cat "$D"/race.$name.$intx.*.log | grep -a '^cancelrace' | sed 's/.*cancelled \([0-9]*\);.*/\1/' | awk '{ s += $1 } END { print s + 0 }')
  echo "   cancelrace ($name, in a transaction: $intx): $n of $clients clients ok, $((rounds * clients)) rounds, B hit by a request that was not for it $hit times, A cancelled $cs times"
  [[ $n == $clients ]] || { echo "   WRONG: cancelrace ($name, tx $intx): $clients lines of ok are due"; bad=1; }
  [[ $cs -gt 0 ]] || { echo "   WRONG: cancelrace ($name, tx $intx): no A was cancelled: the test is empty"; bad=1; }
  [[ $hit == 0 ]] || { echo "   WRONG: cancelrace ($name, tx $intx): B was hit $hit times by a request that was not for it"; bad=1; }
}
if [[ $mode == gap ]]; then
  run gap 0 0 4 ${CANCELRACE_GAP_ROUNDS:-100}
else
  rounds=${CANCELRACE_ROUNDS:-3000}
  printf '"postgres" ""\n' > "$pb/users"
  startpb tx 6760 transaction
  startpb sess 6761 session
  run direct 0 0 8 $((rounds / 8))
  run direct 1 0 8 $((rounds / 8))
  run tx 0 6760 8 $((rounds / 8))
  run tx 1 6760 8 $((rounds / 8))
  run session 0 6761 8 $((rounds / 8))
fi
[[ $bad == 0 ]] || exit 1
