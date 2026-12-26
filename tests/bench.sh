#!/usr/bin/env bash
# The CPU of the client for ROWS * ROUNDS rows of 67 bytes (tests/bench): tests/bench.sh BENCH BENCH2
# [ROWS] [ROUNDS] [RUNS] against a server of its own (tests/pg.sh), the server on cores 0 and 1, the
# client alone on core 2. BENCH has the hand-written loops on pgwire_next (`hand`: no deadline, the
# old yardstick; `hand-wait`: a poller, the clock and a deadline, the yardstick of the limit 1.15)
# and the cursor, BENCH2 the loop on pgwire_rows (information; a second call site of pgwire_rows
# would change the cursor, so it is another program).
# RUNS (at least 13) rounds; in each round every mode runs once, in an order that changes from round
# to round, and the ratios are formed round by round: the figure is the MEDIAN OF THE PAIRED RATIOS
# (docs/DESIGN.md "Speed"), which a busy machine disturbs less than a ratio of medians.
#   limit 1.15   cursor / hand-wait   (the loop a client could ship: it can be left)
#   limit 2.1    cursor with a text copied out / hand   (the old loop: no deadline)
#   information  cursor / hand (the old ratio, printed every time and quoted whenever the client's
#                speed is), cursor / hand on pgwire_rows, hand-wait / hand
# The whole measurement is repeated (up to 3 times, the last is kept) only when a limit lies between the quartiles of
# its ratio, because only then can the machine's noise decide the result: quartiles that are far apart but far below
# the limit are no reason to measure again. Exits 1 if a run fails.
set -uo pipefail
# does a limit lie between the quartiles? `again` when the cursor's (limit 1.15) or the text's (2.1) do, else `keep`
again() { awk -v l="$1" -v h="$2" -v xl="$3" -v xh="$4" 'BEGIN { print ((l <= 1.15 && 1.15 <= h) || (xl <= 2.1 && 2.1 <= xh)) ? "again" : "keep" }'; }
if [[ ${1:-} == --decide ]]; then again "$2" "$3" "$4" "$5"; exit 0; fi
bench=$1 bench2=$2 rows=${3:-1000000} rounds=${4:-5} runs=${5:-13}
[[ $runs -ge 13 ]] || { echo "bench: at least 13 rounds of runs, not $runs"; exit 1; }
P=$(head -1 /tmp/tmp.*/pg/postmaster.pid 2> /dev/null | head -1)
[[ -n $P ]] && taskset -acp 0,1 "$P" > /dev/null 2>&1
TIMEFORMAT='%U %S'
modes=(hand hand-rows hand-wait cursor cursor-text)
# the median, and the lower and upper quartile, of the numbers on stdin: "MED LO HI"
stats() { tr ' ' '\n' | grep . | sort -g | awk '{ a[NR] = $1 } END { printf "%.3f %.3f %.3f", a[int((NR + 1) / 2)], a[int((NR + 3) / 4)], a[int((3 * NR + 1) / 4)] }'; }
for attempt in 1 2 3; do
  declare -A res=()
  echo "attempt $attempt, load average before: $(cut -d' ' -f1-3 /proc/loadavg)"
  for r in $(seq "$runs"); do
    declare -A cur=()
    for k in 0 1 2 3 4; do
      # the order turns round and reverses from round to round
      if (( r % 2 )); then i=$(((k + r) % 5)); else i=$(((9 - k - r % 5) % 5)); fi
      m=${modes[$i]}
      b=$bench; [[ $m == hand-rows ]] && b=$bench2
      t=$({ time taskset -c 2 "$b" "$m" "$rows" "$rounds" > /dev/null; } 2>&1 | tail -1)
      [[ -n $t ]] || { echo "bench $m failed"; exit 1; }
      cur[$m]=$(awk '{ printf "%.3f", $1 + $2 }' <<< "$t")
    done
    for m in "${modes[@]}"; do res[$m]+="${cur[$m]} "; done
    echo "round $r: hand ${cur[hand]}, hand-rows ${cur[hand-rows]}, hand-wait ${cur[hand-wait]}, cursor ${cur[cursor]}, cursor-text ${cur[cursor-text]} (user+sys s)"
  done
  echo "load average after: $(cut -d' ' -f1-3 /proc/loadavg)"
  # a ratio of two modes, round by round
  ratios() { paste -d' ' <(tr ' ' '\n' <<< "${res[$1]}" | grep .) <(tr ' ' '\n' <<< "${res[$2]}" | grep .) | awk '{ printf "%.4f ", $1 / $2 }'; }
  for m in "${modes[@]}"; do echo "$m: median $(stats <<< "${res[$m]}" | cut -d' ' -f1) s"; done
  rc=$(ratios cursor hand-wait); rx=$(ratios cursor-text hand); ro=$(ratios cursor hand); rr=$(ratios cursor hand-rows); rw=$(ratios hand-wait hand)
  read -r c cl ch <<< "$(stats <<< "$rc")"
  read -r x xl xh <<< "$(stats <<< "$rx")"
  read -r o _ _ <<< "$(stats <<< "$ro")"
  read -r q _ _ <<< "$(stats <<< "$rr")"
  read -r w _ _ <<< "$(stats <<< "$rw")"
  [[ $(again "$cl" "$ch" "$xl" "$xh") == keep ]] && break
  echo "a limit lies between the quartiles (cursor $cl to $ch, text $xl to $xh): measuring again"
done
echo "paired ratios over $runs rounds of 5 modes, cursor/hand-wait quartiles $cl to $ch"
echo "information: cursor to the old loop (no deadline) $o; cursor to the loop on pgwire_rows $q; the loop with a deadline to the old loop $w"
echo "ratio: cursor $c to the loop with a deadline (limit 1.15), with text $x to the old loop (limit 2.1); old ratio, cursor to the old loop, $o"
