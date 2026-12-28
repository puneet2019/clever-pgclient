#!/usr/bin/env bash
# The time limit strikes a batch, a pipeline or a script (tests/cancelser), inside tests/pg.sh: tests/cancelser.sh BINARY. The real server (the results, the connection that stays or is closed, the data), results that arrive around the limit (no
# failure means every row), random series against a second connection that counts the rows, and three scripted cases judged by the cancels that ARRIVE (tests/cancel/srv.pl).
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bin=$1
dir=$(dirname "$0")
out=$(dirname "$bin")
bad=0
# the logs of an earlier run (a --full run has more of them) would be counted with the ones of this run
rm -f "$out"/cancelser.rows.*.log "$out"/cancelser.model.*.log
tmo 60 "$bin" prep > /dev/null 2>&1 < /dev/null
tmo 120 "$bin" real > "$out/cancelser.real.log" 2>&1 < /dev/null || bad=1
grep -a '^cancelser' "$out/cancelser.real.log" | sed 's/^/   /'
[[ $(grep -ac '^cancelser: .*: ok$' "$out/cancelser.real.log") == 5 ]] || { echo "   WRONG: cancelser: the real server: 5 lines of ok are due"; bad=1; }
tmo 120 "$bin" standby > "$out/cancelser.standby.log" 2>&1 < /dev/null || bad=1
grep -a '^cancelser standby' "$out/cancelser.standby.log" | sed 's/^/   /'
[[ $(grep -ac '^cancelser standby [a-z ]*: .*: ok$' "$out/cancelser.standby.log") == 4 ]] || { echo "   WRONG: cancelser standby: 4 lines of ok are due"; bad=1; }
perl "$dir/cancel/slowcancel.pl" ${CANCELSER_PROXY:-6774} $PGPORT 400 3000 > /dev/null 2>&1 < /dev/null &
proxy=$!
"$dir/waitport.sh" ${CANCELSER_PROXY:-6774} "$proxy" || bad=1
# CANCELSER_LATER_ROUNDS=50 repeats the two cases of `later` (a soak: a bound of time that the machine can break shows up in some round)
for x in sleep standby; do
  for round in $(seq ${CANCELSER_LATER_ROUNDS:-1}); do
    tmo 60 "$bin" later ${CANCELSER_PROXY:-6774} $x > "$out/cancelser.later.$x.log" 2>&1 < /dev/null || bad=1
    grep -a '^cancelser later' "$out/cancelser.later.$x.log" | sed 's/^/   /'
    [[ $(grep -ac "^cancelser later $x: .*: ok$" "$out/cancelser.later.$x.log") == 1 ]] || { echo "   WRONG: cancelser later $x (round $round): no line of ok: $(cat "$out/cancelser.later.$x.log")"; bad=1; }
  done
done
kill $proxy 2> /dev/null || true
tmo 60 "$bin" twice > "$out/cancelser.twice.log" 2>&1 < /dev/null || bad=1
grep -a '^cancelser twice' "$out/cancelser.twice.log" | sed 's/^/   /'
[[ $(grep -ac '^cancelser twice.*: ok$' "$out/cancelser.twice.log") == 1 ]] || { echo "   WRONG: cancelser twice: one line of ok is due"; bad=1; }
pids=()
for n in 1 40 300; do
  for kind in 1 2; do
    tmo 200 "$bin" rows $n ${CANCELSER_ROUNDS:-24} $kind > "$out/cancelser.rows.$n.$kind.log" 2>&1 < /dev/null &
    pids+=($!)
  done
done
for p in "${pids[@]}"; do wait $p || bad=1; done
cat "$out"/cancelser.rows.*.log | grep -a '^cancelser rows' | sed 's/^/   /'
[[ $(cat "$out"/cancelser.rows.*.log | grep -ac '^cancelser rows [0-9]* [a-z]*: .*: ok$') == 6 ]] || { echo "   WRONG: cancelser rows: 6 lines of ok are due"; bad=1; }
late=$(cat "$out"/cancelser.rows.*.log | grep -a '^cancelser rows' | sed 's/.*(of them after the limit \([0-9]*\)).*/\1/' | awk '{ s += $1 } END { print s + 0 }')
fails=$(cat "$out"/cancelser.rows.*.log | grep -a '^cancelser rows' | sed 's/.*the series failed \([0-9]*\),.*/\1/' | awk '{ s += $1 } END { print s + 0 }')
echo "   cancelser rows: results given whole after the limit $late, series that failed $fails"
[[ $late -gt 0 && $fails -gt 0 ]] || { echo "   WRONG: cancelser rows: the test is empty (no result was given after the limit, or no series failed)"; bad=1; }
pids=()
for seed in 1 2 3 4; do
  tmo 280 "$bin" model ${CANCELSER_MODEL:-50} $seed > "$out/cancelser.model.$seed.log" 2>&1 < /dev/null &
  pids+=($!)
done
for p in "${pids[@]}"; do wait $p || bad=1; done
cat "$out"/cancelser.model.*.log | grep -a '^cancelser model' | sed 's/^/   /'
[[ $(cat "$out"/cancelser.model.*.log | grep -ac '^cancelser model seed [0-9]*: .*: ok$') == 4 ]] || { echo "   WRONG: cancelser model: 4 lines of ok are due"; bad=1; }
sp=${CANCELSER_PORT:-6770}
for kase in commitscript plainscript deafpipe bigbatch finbatch finscript finpipe late57 lateok hangbig endscript prepscript commitbatch commitpipe uncleanbatch two57 ownbatch ownpipe ownscript slowbatch hangpipe fintx finseq own23; do
  smode=ignore
  [[ $kase == deafpipe ]] && smode=deaf
  [[ $kase == finbatch || $kase == finscript || $kase == fintx || $kase == finseq ]] && smode=finish
  [[ $kase == own23 ]] && smode=late23
  [[ $kase == finpipe ]] && smode=finish2
  [[ $kase == late57 || $kase == lateok ]] && smode=$kase
  [[ $kase == uncleanbatch ]] && smode=resetfinish
  [[ $kase == hangbig ]] && smode=hang
  [[ $kase == hangpipe ]] && smode=hangall
  [[ $kase == two57 ]] && smode=two57
  [[ $kase == ownbatch || $kase == ownpipe || $kase == ownscript ]] && smode=ownerr
  [[ $kase == slowbatch ]] && smode=slowend15
  lg="$out/cancelser.srv.$kase.log"
  : > "$lg"
  perl "$dir/cancel/srv.pl" $sp $smode "$lg" > /dev/null 2>&1 < /dev/null &
  s=$!
  "$dir/waitport.sh" $sp "$s" || { bad=1; break; }
  tmo 60 "$bin" script $kase $sp > "$out/cancelser.script.$kase.log" 2>&1 < /dev/null || bad=1
  grep -a '^cancelser script' "$out/cancelser.script.$kase.log" | sed 's/^/   /'
  [[ $(grep -ac "^cancelser script $kase: .*: ok$" "$out/cancelser.script.$kase.log") == 1 ]] || { echo "   WRONG: cancelser script $kase: no line of ok"; bad=1; }
  "$dir/srvsync.sh" $sp "$lg" $s || bad=1
  kill $s 2> /dev/null
  wait $s 2> /dev/null
  cancels=$(grep -ac '^cancel$' "$lg")
  echo "   cancelser script $kase: the server saw $cancels cancels"
  case $kase in
    commitscript | endscript | prepscript | commitbatch | commitpipe | deafpipe) [[ $cancels == 0 ]] || { echo "   WRONG: cancelser script $kase: $cancels cancels arrived, none is due"; bad=1; } ;;
    finbatch | finscript | finpipe | late57 | lateok | uncleanbatch | fintx | finseq | own23 | two57 | ownbatch | ownpipe | ownscript | slowbatch) [[ $cancels == 1 ]] || { echo "   WRONG: cancelser script $kase: $cancels cancels arrived, exactly 1 is due"; bad=1; } ;;
    bigbatch | hangbig | hangpipe) [[ $cancels == 1 ]] || { echo "   WRONG: cancelser script bigbatch: $cancels cancels arrived, exactly 1 is due"; bad=1; } ;;
    plainscript) [[ $cancels -ge 1 && $cancels -le 2 ]] || { echo "   WRONG: cancelser script plainscript: $cancels cancels arrived, 1 is due (a series gets one cancel)"; bad=1; } ;;
  esac
  sp=$((sp + 1))
done
[[ $bad == 0 ]] || exit 1
exit 0
