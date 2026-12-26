#!/usr/bin/env bash
# The enumeration over the exits of a series (tests/seriesexits): every exit x every phase x 4 lists x 3 kinds x 3 contexts, with the proxy of tests/seriesdc/px.pl for the BEGIN that fails and the loss, then EVERY
# public call after the exit (17 steps, with and without err() in between: ee). Part 1: all cases in one process, the invariants of the table of states. Part 2: each case in a process of its own with a limit of 8 s, which says which
# step never returned. tests/seriesexits.sh BINARY, inside tests/pg.sh.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bin=$1
dir=$(dirname "$0")
out=$(dirname "$bin")
bad=0
perl "$dir/seriesdc/px.pl" 6392 "$PGPORT" > /dev/null 2>&1 &
c=$!
"$dir/waitport.sh" 6392 $c || exit 1
t0=$SECONDS
tmo 550 "$bin" 6392 > "$out/seriesexits.log" 2>&1 < /dev/null || bad=1
echo "   $(grep -a '^seriesexits:' "$out/seriesexits.log" | cut -c1-200) in $((SECONDS - t0)) s"
grep -a '^EMPTY\|^HIDDEN\|^UNUSABLE\|^SLOW\|^POST\|^TRUE' "$out/seriesexits.log" | head -12 | cut -c1-300 | sed 's/^/   /'
# part 2: every case, then every public call after it, in a process of its own
t1=$SECONDS
N=$("$bin" 6392 count 2> /dev/null < /dev/null | sed -n 's/^count //p')
hung=0; badc=0; ran=0
step=${EXITS_STEP:-1}
for ((i = 1; i <= N; i += step)); do
  o=$(timeout 8 "$bin" 6392 $i 2>&1 < /dev/null); rc=$?
  ran=$((ran + 1))
  if [[ $rc == 124 ]]; then hung=$((hung + 1)); bad=1; [[ $hung -le 5 ]] && echo "   HUNG case $i: the last line was: $(echo "$o" | grep -a '^step' | tail -1)"
  elif [[ $rc != 0 ]]; then badc=$((badc + 1)); bad=1; [[ $badc -le 5 ]] && echo "   WRONG case $i (exit $rc): $(echo "$o" | grep -a '^EMPTY\|^HIDDEN\|^UNUSABLE\|^SLOW\|^POST\|^TRUE' | head -2 | cut -c1-260)"
  fi
done
echo "   seriesexits steps: $ran cases of $N each with every public call after its exit, $hung hung, $badc wrong, $((SECONDS - t1)) s"
"$dir/gone.sh" "$c" || { echo "   WRONG: the proxy is still there"; bad=1; }
[[ $bad == 0 ]] || exit 1
