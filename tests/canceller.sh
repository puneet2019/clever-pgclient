#!/usr/bin/env bash
# The handle with which another task cancels a running call (tests/canceller), inside tests/pg.sh: tests/canceller.sh BINARY. The scripted cases (tests/cancel/srv.pl) are judged by what ARRIVES at the server (the
# cancels counted, the number of queries, whether a cancel connection was still open when the next query came), not by a clock; then the real server; then the race (CANCELLER_ROUNDS rounds, default 3,000, split over 8 clients that run
# side by side: the race is as rare on each as it would be on one, but the suite takes a few seconds).
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bin=$1
dir=$(dirname "$0")
out=$(dirname "$bin")
bad=0
sp=${CANCELLER_PORT:-6740}
for kase in idle closed gaveup waits swallow waitsbatch waitspipe gatelimit nolisten diemid refused refusedpipe; do
  smode=plain
  case $kase in gaveup | gatelimit) smode=hangend ;; waits | waitsbatch | waitspipe) smode=slowend ;; swallow) smode=swallow1 ;; nolisten) smode=nolisten ;; diemid) smode=diemid ;; esac
  lg="$out/canceller.srv.$kase.log"
  : > "$lg"
  SRV_ANSWER_MS=3000 SRV_SLOWEND_MS=1800 perl "$dir/cancel/srv.pl" $sp $smode "$lg" > /dev/null 2>&1 < /dev/null &
  s=$!
  "$dir/waitport.sh" $sp "$s" || { bad=1; break; }
  tmo 60 "$bin" script $kase $sp > "$out/canceller.$kase.log" 2>&1 < /dev/null || bad=1
  grep -a '^canceller' "$out/canceller.$kase.log" | sed 's/^/   /'
  [[ $(grep -ac "^canceller $kase: .*: ok$" "$out/canceller.$kase.log") == 1 ]] || { echo "   WRONG: canceller $kase: no line of ok"; bad=1; }
  if [[ $kase == nolisten ]]; then
    # the server does not accept more connections in this mode (no ping): its two queries are the event
    for _ in $(seq 400); do [[ $(grep -ac '^query ' "$lg") -ge 2 ]] && break; sleep 0.05; done
  else
    "$dir/srvsync.sh" $sp "$lg" $s || bad=1
  fi
  kill $s 2> /dev/null
  wait $s 2> /dev/null
  cancels=$(grep -ac '^cancel$' "$lg")
  queries=$(grep -ac '^query ' "$lg")
  echo "   canceller $kase: the server saw $cancels cancels and $queries queries"
  # the key is in no line of the program and no line of the server's log
  if grep -aiq '2309737967\|89abcdef' "$out/canceller.$kase.log"; then echo "   WRONG: canceller $kase: the key is in the output"; bad=1; fi
  case $kase in
    idle | closed | diemid | refused | refusedpipe) [[ $cancels == 0 ]] || { echo "   WRONG: canceller $kase: $cancels cancels arrived, none is due (nothing was running)"; bad=1; } ;;
    gaveup) [[ $queries == 1 && $cancels == 1 ]] || { echo "   WRONG: canceller gaveup: $queries queries and $cancels cancels, 1 and 1 are due (the next call must send nothing)"; bad=1; } ;;
    gatelimit) [[ $queries == 1 ]] || { echo "   WRONG: canceller gatelimit: $queries queries, 1 is due (the call that the limit struck at the gate sent nothing)"; bad=1; } ;;
    nolisten) [[ $cancels == 0 ]] || { echo "   WRONG: canceller nolisten: $cancels cancels"; bad=1; } ;;
    waits | waitsbatch | waitspipe)
      [[ $cancels == 1 ]] || { echo "   WRONG: canceller $kase: $cancels cancels"; bad=1; }
      grep -aq '^query 2 cancels_open=0$' "$lg" || { echo "   WRONG: canceller $kase: the next query came while a cancel connection was still open: $(grep -a '^query 2' "$lg")"; bad=1; } ;;
    swallow) [[ $cancels == 2 ]] || { echo "   WRONG: canceller swallow: $cancels cancels arrived, 2 are due (the second is the one that is sent again)"; bad=1; } ;;
  esac
  sp=$((sp + 1))
done
# 1,000 requests of the handle while one call runs: the descriptors of the process (a cancel connection and its poller that are not closed would show as a count that grows)
: > "$out/canceller.srv.handles.log"
perl "$dir/cancel/srv.pl" $sp ignore "$out/canceller.srv.handles.log" > /dev/null 2>&1 < /dev/null &
s=$!
"$dir/waitport.sh" $sp "$s" || bad=1
"$bin" handles 1000 $sp > "$out/canceller.handles.log" 2>&1 < /dev/null &
pid=$!
lo=999; hi=0; last=0
for _ in $(seq 400); do
  [[ -d /proc/$pid/fd ]] || break
  n=$(ls /proc/$pid/fd 2> /dev/null | wc -l)
  [[ $n -gt 0 ]] || break
  last=$n
  [[ $n -lt $lo ]] && lo=$n
  [[ $n -gt $hi ]] && hi=$n
  sleep 0.05
done
wait $pid || bad=1
kill $s 2> /dev/null; wait $s 2> /dev/null
grep -a '^canceller handles' "$out/canceller.handles.log" | sed 's/^/   /'
[[ $(grep -ac '^canceller handles: .*: ok$' "$out/canceller.handles.log") == 1 ]] || { echo "   WRONG: canceller handles: no line of ok"; bad=1; }
echo "   canceller handles: descriptors of the process during 1,000 requests: least $lo, most $hi, last seen $last"
# two tasks at work (the call and the requests), a cancel connection with its poller and the naps of the gate: a few more than one task; a connection that is not closed would add one for each of the 1,000 requests
[[ $hi -gt 0 && $((hi - lo)) -le 20 && $last -le $((lo + 8)) ]] || { echo "   WRONG: canceller handles: the descriptors grew ($lo to $hi, last $last)"; bad=1; }
sp=$((sp + 1))
tmo 120 "$bin" real > "$out/canceller.real.log" 2>&1 < /dev/null || bad=1
grep -a '^canceller' "$out/canceller.real.log" | sed 's/^/   /'
[[ $(grep -ac '^canceller real: .*: ok$' "$out/canceller.real.log") == 9 ]] || { echo "   WRONG: canceller real: 9 lines of ok are due"; bad=1; }
tmo 60 "$bin" ghost > "$out/canceller.ghost.log" 2>&1 < /dev/null || bad=1
grep -a '^canceller ghost' "$out/canceller.ghost.log" | sed 's/^/   /'
[[ $(grep -ac '^canceller ghost: .*: ok$' "$out/canceller.ghost.log") == 1 ]] || { echo "   WRONG: canceller ghost: no line of ok"; bad=1; }
for ask in 0 1; do
  tmo 60 "$bin" stale $ask > "$out/canceller.stale.$ask.log" 2>&1 < /dev/null || bad=1
  grep -a '^canceller stale' "$out/canceller.stale.$ask.log" | sed 's/^/   /'
  [[ $(grep -ac '^canceller stale .*: ok$' "$out/canceller.stale.$ask.log") == 1 ]] || { echo "   WRONG: canceller stale $ask: no line of ok"; bad=1; }
done
[[ $bad == 0 ]] || exit 1
exit 0
