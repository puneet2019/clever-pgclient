#!/usr/bin/env bash
# The speed of COPY against psql's \copy in binary from a file: tests/copyspeed.sh BINARY [ROUNDS] [ROWS] [SUSPENDED BINARY], inside tests/pg.sh. SHAPE=wide: rows of ten columns, text and numeric among them. The same rows for all, a new
# unlogged table for each run (so the server does as little as it can and the client's part weighs most; fsync is off), the server on cores 0 and 1, the client on core 2. The order
# turns with each round. Wall time, and the processor time of the client, of whole processes; the start of each program and its login are measured apart (idle) and also subtracted.
set -uo pipefail
bin=$1 rounds=${2:-5} rows=${3:-1000000} susp=${4:-} shape=${SHAPE:-narrow}
if [[ $shape == wide ]]; then
  cols="id int8, name text, city text, amount numeric, price numeric, qty int4, made timestamptz, active bool, score float8, note text"
  make="SELECT g, 'customer ' || g % 1000, 'Rotterdam', (g % 1000 || '.' || g % 1000 % 90 + 10)::numeric, g * 1000, g % 50, '2000-01-01 00:00:00+00'::timestamptz + (800000000 + g) * interval '1 second', g % 2 = 0, g / 2.0::float8, repeat('abcdefghijklmnopqrst', 3)"
else
  cols="a int8, b int4, c float8, d text"
  make="SELECT g, g % 1000003, g / 2.0::float8, 'abcdefghijklmnopqrst'"
fi
P=$(pgrep -o -x postgres)
[[ -n $P ]] && taskset -acp 0,1 "$P" > /dev/null 2>&1
q() { psql -X -q -A -t -v ON_ERROR_STOP=1 -h 127.0.0.1 -p "$PGPORT" -U postgres -d postgres "$@"; }
F=$(mktemp)
trap 'rm -f "$F" "$F.err" "$F.txt"' EXIT
fresh() { q -c "SET client_min_messages = error" -c "DROP TABLE IF EXISTS sp, pgbench_history, pgbench_accounts, pgbench_tellers, pgbench_branches" -c "CREATE UNLOGGED TABLE sp ($cols)" -c "CHECKPOINT"; }
fresh
q -c "INSERT INTO sp $make FROM generate_series(0, $rows - 1) g" -c "\\copy sp to '$F' (format binary)" -c "\\copy sp to '$F.txt'" || exit 1
echo "copyspeed: $shape, $rows rows, the binary file has $(stat -c %s "$F") bytes, the text $(stat -c %s "$F.txt"); load average $(cut -d' ' -f1-3 /proc/loadavg)"
sums="SELECT count(*), sum(hashtextextended(sp::text, 0)) FROM sp"
sum0=$(q -c "$sums")
psq() { taskset -c 2 psql -X -q -h 127.0.0.1 -p "$PGPORT" -U postgres -d postgres "$@"; }
run() {
  case $1 in
    psql-binary) psq -c "\\copy sp from '$F' (format binary)" ;;
    psql-text) psq -c "\\copy sp from '$F.txt'" ;;
    psql-idle) psq -c "SELECT 1" ;;
    ours) taskset -c 2 "$bin" rows "$rows" "$shape" ;;
    ours-twice) taskset -c 2 "$bin" twice "$rows" "$shape" ;;
    ours-suspended) taskset -c 2 "$susp" rows "$rows" "$shape" ;;
    ours-bytes) taskset -c 2 "$bin" bytes "$rows" ;;
    ours-loop) taskset -c 2 "$bin" loop "$rows" "$shape" ;;
    ours-insert) taskset -c 2 "$bin" insert $((rows / 10)) ;;
    pgbench-i) taskset -c 2 pgbench -q -i -I tg -s $((rows / 100000)) --unlogged-tables -h 127.0.0.1 -p "$PGPORT" -U postgres postgres ;;
    ours-idle) taskset -c 2 "$bin" idle 0 ;;
  esac
}
# ours-insert: a tenth of the rows; pgbench-i: its own table of as many rows (4 columns, 97 bytes), made by its own loop and sent as text
modes=(psql-binary ours psql-text ours-twice ours-loop psql-idle ours-idle)
[[ $shape == wide ]] || modes+=(ours-bytes ours-insert pgbench-i)
[[ -n $susp ]] && modes+=(ours-suspended)
n=${#modes[@]}
declare -A wall cpu
TIMEFORMAT='%R %U %S'
for ((r = 0; r < rounds; r++)); do
  for ((k = 0; k < n; k++)); do
    m=${modes[$(((k + r) % n))]}
    fresh
    t=$({ time run "$m" > /dev/null 2> "$F.err"; } 2>&1) || { echo "WRONG: $m failed ($t) $(cat "$F.err")"; exit 1; }
    case $m in
      ours | ours-twice | ours-suspended | psql-*y | psql-text)
        [[ $(q -c "$sums") == "$sum0" ]] || { echo "WRONG: $m stored other rows"; exit 1; } ;;
    esac
    wall[$m]+="${t%% *} "
    cpu[$m]+="$(awk '{ printf "%.3f", $2 + $3 }' <<< "$t") "
  done
done
stats() { tr ' ' '\n' | grep . | sort -g | awk '{ a[NR] = $1 } END { printf "%.3f (%.3f to %.3f)", a[int((NR + 1) / 2)], a[1], a[NR] }'; }
mid() { tr ' ' '\n' | grep . | sort -g | awk '{ a[NR] = $1 } END { print a[int((NR + 1) / 2)] }'; }
for m in "${modes[@]}"; do
  ratio=$(paste -d' ' <(tr ' ' '\n' <<< "${wall[$m]}" | grep .) <(tr ' ' '\n' <<< "${wall[psql-binary]}" | grep .) | awk '{ printf "%.4f ", $1 / $2 }' | stats)
  printf 'copyspeed: %-15s wall %s s, client CPU %s s, wall to psql-binary %s\n' "$m" "$(stats <<< "${wall[$m]}")" "$(stats <<< "${cpu[$m]}")" "$ratio"
done
for m in ours ours-twice ours-loop ${susp:+ours-suspended}; do
  awk -v m="$m" -v a="$(mid <<< "${wall[$m]}")" -v i="$(mid <<< "${wall[ours-idle]}")" -v p="$(mid <<< "${wall[psql-binary]}")" -v j="$(mid <<< "${wall[psql-idle]}")" \
    -v c="$(mid <<< "${cpu[$m]}")" -v ci="$(mid <<< "${cpu[ours-idle]}")" -v rows="$rows" \
    'BEGIN { printf "copyspeed: %s without start and login: %.3f of the time of psql-binary, %.0f ns of client CPU for a row\n", m, (a - i) / (p - j), (c - ci) * 1e9 / rows }'
done
echo "copyspeed: load average after: $(cut -d' ' -f1-3 /proc/loadavg)"
