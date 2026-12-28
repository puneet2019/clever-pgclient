#!/usr/bin/env bash
# A call that the limit strikes, with both connections cut (tests/cancelkill): tests/cancelkill.sh BINARY, inside tests/pg.sh. Four clients side by side, each with a proxy of its own (tests/kill/cut.pl, ports CANCELKILL_PORT + 0 to 3).
# Cancel connection (what the proxy does with the CancelRequest is in the file CK_CTL, one setting for each run of the program): passed on, cut after N bytes of the 16, reset after N bytes, reset behind the whole request, late, held for good. The
# default set is a part of them; CANCELKILL_FULL=1 runs every N and every K. Main connection: cut after K bytes of the answer to the struck flight, K from 0 to 112 (the default set takes every third). Five kinds of call each time.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bin=$1
dir=$(dirname "$0")
out=$(dirname "$bin")
bad=0
full=${CANCELKILL_FULL:-0}
base=${CANCELKILL_PORT:-6790}
psql -X -q -h 127.0.0.1 -p "$PGPORT" -U postgres -c "CREATE TABLE ck (id int8)" > /dev/null
# the logs of an earlier run (a --full run has more of them) would be counted with the ones of this run
rm -f "$out"/cancelkill.cancel.*.log "$out"/cancelkill.main.*.log
cutters=()
for i in 0 1 2 3; do
  echo "-" > "$out/cancelkill.ctl.$i"
  CK_CTL="$out/cancelkill.ctl.$i" perl "$dir/kill/cut.pl" $((base + i)) "$PGPORT" > /dev/null 2>&1 < /dev/null &
  cutters+=($!)
done
for i in 0 1 2 3; do "$dir/waitport.sh" $((base + i)) "${cutters[$i]}" || exit 1; done
if [[ $full == 1 ]]; then
  cmodes="- $(for n in $(seq 0 16); do echo c$n; done) $(for n in $(seq 0 16); do echo r$n; done) e0 e16 d100 d400 h"
  kstep=1
else
  cmodes="- c0 c1 c4 c8 c15 c16 r0 r3 r8 r16 e0 d300 h"
  kstep=3
fi
# the cancel connection: the modes are shared out over the four clients, each client runs its modes one after the other
client() { # C
  local c=$1 i=0 m rc=0
  for m in $cmodes; do
    if [[ $((i % 4)) == $c ]]; then
      echo "$m" > "$out/cancelkill.ctl.$c"
      tmo 280 "$bin" cancel $((base + c)) 0 0 "cancel[$m]" $((c * 100 + i)) > "$out/cancelkill.cancel.$c.$i.log" 2>&1 < /dev/null || rc=1
    fi
    i=$((i + 1))
  done
  echo "-" > "$out/cancelkill.ctl.$c"
  # the main connection: cut after K bytes of the answer to the struck flight, K over a quarter of 0 to 112 for this client
  tmo 280 "$bin" main $((base + c)) $((c * 28)) $((c * 28 + 28)) "main[$c]" $((500 + c)) $kstep > "$out/cancelkill.main.$c.log" 2>&1 < /dev/null || rc=1
  return $rc
}
pids=()
for c in 0 1 2 3; do
  client $c &
  pids+=($!)
done
for p in "${pids[@]}"; do wait $p || bad=1; done
cat "$out"/cancelkill.cancel.*.log "$out"/cancelkill.main.*.log | grep -a '^cancelkill' | grep -a 'WRONG' | sed 's/^/   /'
nc=$(cat "$out"/cancelkill.cancel.*.log | grep -a '^cancelkill .*: [0-9]* cases, wrong 0: ok$' | wc -l | tr -d ' ')
nm=$(cat "$out"/cancelkill.main.*.log | grep -a '^cancelkill .*: [0-9]* cases, wrong 0: ok$' | wc -l | tr -d ' ')
cases=$(cat "$out"/cancelkill.*.log | grep -a '^cancelkill .*: [0-9]* cases, wrong' | sed 's/.*: \([0-9]*\) cases.*/\1/' | awk '{ s += $1 } END { print s + 0 }')
echo "   cancelkill: $cases cases; cancel connection: $nc runs of the program ok ($(echo $cmodes | wc -w | tr -d ' ') settings); main connection: $nm runs ok (every ${kstep}th byte of 0 to 112)"
want=$(echo $cmodes | wc -w | tr -d ' ')
[[ $nc == $want && $nm == 4 ]] || { echo "   WRONG: cancelkill: $want runs of the cancel connection and 4 of the main connection are due"; bad=1; }
for c in "${cutters[@]}"; do kill $c 2> /dev/null || true; done
exit $bad
