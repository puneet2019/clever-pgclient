#!/usr/bin/env bash
# The cancel of a single flight (tests/cancel): tests/cancel.sh BINARY, inside tests/pg.sh. The cases against the real server, then each scripted case (tests/cancel/srv.pl) with its own server, and 1,000 strikes in
# a row with the descriptors of the process watched meanwhile (a cancel connection and its poller that are not closed would show as a count that grows).
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bin=$1
dir=$(dirname "$0")
out=$(dirname "$bin")
bad=0
tmo 300 "$bin" real > "$out/cancel.real.log" 2>&1 < /dev/null || bad=1
grep -a '^cancel' "$out/cancel.real.log" | sed 's/^/   /'
[[ $(grep -ac '^cancel: .*: ok$' "$out/cancel.real.log") == 8 ]] || { echo "   WRONG: cancel: the real server: 8 lines of ok are due"; bad=1; }
tmo 60 "$bin" v6 > "$out/cancel.v6.log" 2>&1 < /dev/null || bad=1
grep -a '^cancel v6' "$out/cancel.v6.log" | sed 's/^/   /'
[[ $(grep -ac '^cancel v6: .*\(: ok\|NOT TESTED.*\)$' "$out/cancel.v6.log") == 1 ]] || { echo "   WRONG: cancel v6: one line is due"; bad=1; }
tmo 60 "$bin" dealloc > "$out/cancel.dealloc.log" 2>&1 < /dev/null || bad=1
grep -a '^cancel dealloc' "$out/cancel.dealloc.log" | sed 's/^/   /'
[[ $(grep -ac '^cancel dealloc: .*: ok$' "$out/cancel.dealloc.log") == 12 ]] || { echo "   WRONG: cancel dealloc: 12 lines of ok are due"; bad=1; }
tmo 60 "$bin" dc > "$out/cancel.dc.log" 2>&1 < /dev/null || bad=1
grep -a '^cancel dc' "$out/cancel.dc.log" | sed 's/^/   /'
[[ $(grep -ac '^cancel dc: .*: ok$' "$out/cancel.dc.log") == 8 ]] || { echo "   WRONG: cancel dc: 8 lines of ok are due"; bad=1; }
tmo 60 "$bin" txcase > "$out/cancel.tx.log" 2>&1 < /dev/null || bad=1
grep -a '^cancel tx' "$out/cancel.tx.log" | sed 's/^/   /'
[[ $(grep -ac '^cancel tx: .*: ok$' "$out/cancel.tx.log") == 3 ]] || { echo "   WRONG: cancel tx: 3 lines of ok are due"; bad=1; }
# results that arrive around the limit: no failure means every row (tests/cancel/main.clvr, mode rows): twice, the second time with every client stopped for 150 ms now and then
for variant in still stopped; do
  pids=()
  for n in 0 1 2 40 64 65 300 5000; do
    "$bin" rows $n 12 > "$out/cancel.rows.$variant.$n.log" 2>&1 < /dev/null &
    pids+=($!)
  done
  if [[ $variant == stopped ]]; then
    for _ in $(seq 400); do
      alive=0
      for p in "${pids[@]}"; do kill -0 $p 2> /dev/null && alive=1; done
      [[ $alive == 1 ]] || break
      sleep 0.07
      for p in "${pids[@]}"; do kill -STOP $p 2> /dev/null; done
      sleep 0.15
      for p in "${pids[@]}"; do kill -CONT $p 2> /dev/null; done
    done
  fi
  for p in "${pids[@]}"; do wait $p || bad=1; done
  cat "$out"/cancel.rows.$variant.*.log | grep -a '^cancel rows' | sed "s/^/   [$variant] /" | grep -a "WRONG\|silence [1-9]\|n [0-9]* way"
  lines=$(cat "$out"/cancel.rows.$variant.*.log | grep -ac '^cancel rows [0-9]* [a-z]*: .*: ok$')
  fails=$(cat "$out"/cancel.rows.$variant.*.log | grep -a '^cancel rows [0-9]* [a-z]*: ' | sed 's/.*failed \([0-9]*\) (Timeout.*/\1/' | awk '{ s += $1 } END { print s + 0 }')
  lates=$(cat "$out"/cancel.rows.$variant.*.log | grep -a '^cancel rows [0-9]* [a-z]*: ' | sed 's/.*(of them \([0-9]*\) after.*/\1/' | awk '{ s += $1 } END { print s + 0 }')
  laters=$(cat "$out"/cancel.rows.$variant.*.log | grep -a '^cancel rows [0-9]* [a-z]*: ' | sed 's/.*after the limit, \([0-9]*\) of those.*/\1/' | awk '{ s += $1 } END { print s + 0 }')
  echo "   cancel rows [$variant]: $lines of 40 lines ok; calls that ended with a failure $fails; calls that succeeded after the limit (the last look) $lates, on the third statement of a connection or later $laters"
  [[ $lines == 40 ]] || { echo "   WRONG: cancel rows [$variant]: 40 lines of ok are due"; bad=1; }
  [[ ${fails:-0} -gt 0 ]] || { echo "   WRONG: cancel rows [$variant]: no call ended with a failure: the test is empty"; bad=1; }
  # a call that succeeds after the limit (the last look was needed) is judged for [stopped], where the client is stopped now and then and every statement that ends in the meantime is there when it wakes: it cannot be missed. For [still]
  # it depends on how late the server's timer wakes the statement (a quiet machine can miss it), so [still] is judged by its rows only, and by the number of calls that the limit struck
  [[ $variant != still ]] || continue
  [[ ${laters:-0} -gt 0 ]] || { echo "   WRONG: cancel rows [$variant]: no call succeeded after the limit on the third statement of a connection or later: only the first statements have a last look?"; bad=1; }
  [[ ${lates:-0} -gt 0 ]] || { echo "   WRONG: cancel rows [$variant]: no call succeeded after the limit: the last look was never needed, the test is empty"; bad=1; }
done
sp=${CANCEL_PORT:-6700}
for mode in finish ownerr fatal ignore hang resetfinish burst unasked commit repeat bind57 bind57s lateA lateB srv57 blackhole late endless bigcancel closelisten z57 eof57 fatal57 untyped deaf bigrow; do
  lg="$out/cancel.srv.$mode.log"
  : > "$lg"
  smode=$mode
  [[ $mode != commit ]] || smode=ignore
  perl "$dir/cancel/srv.pl" $sp $smode "$lg" > /dev/null 2>&1 < /dev/null &
  s=$!
  "$dir/waitport.sh" $sp "$s" || { bad=1; break; }
  if [[ $mode == lateA || $mode == lateB ]]; then
    # the client is stopped from 60 ms to 460 ms: its limit (300 ms) is over when it wakes, and the answer (0.1 s late) is in its socket
    "$bin" script $mode $sp > "$out/cancel.script.$mode.log" 2>&1 < /dev/null &
    pc=$!
    # stopped when the server says that the fourth query has come (the client waits for its answer, which is 0.1 s late), not after a time
    for _ in $(seq 400); do grep -aq '^fourth$' "$lg" && break; sleep 0.01; done
    kill -STOP $pc 2> /dev/null || true
    sleep 0.4
    kill -CONT $pc 2> /dev/null || true
    wait $pc || bad=1
  else
    tmo 60 "$bin" script $mode $sp > "$out/cancel.script.$mode.log" 2>&1 < /dev/null || bad=1
  fi
  grep -a '^cancel' "$out/cancel.script.$mode.log" | sed 's/^/   /'
  [[ $(grep -ac "^cancel script $mode: .*: ok$" "$out/cancel.script.$mode.log") == 1 ]] || { echo "   WRONG: cancel script $mode: no line of ok"; bad=1; }
  "$dir/srvsync.sh" $sp "$lg" $s || bad=1
  kill $s 2> /dev/null
  wait $s 2> /dev/null
  cancels=$(grep -ac '^cancel$' "$lg")
  keys=$(grep -ac '^cancel key ok$' "$lg")
  queries=$(grep -ac '^query ' "$lg")
  case $mode in
    burst)
      # a success never follows a cancel: a line that says no error has no cancel behind it
      if grep -aq "^cancel script burst: .*failure no error" "$out/cancel.script.burst.log"; then
        [[ $cancels == 0 ]] || { echo "   WRONG: cancel script burst: the call succeeded but the server saw $cancels cancels"; bad=1; }
      fi ;;
    unasked | commit)
      [[ $cancels == 0 ]] || { echo "   WRONG: cancel script $mode: the server saw $cancels cancels, none is due"; bad=1; } ;;
    blackhole)
      [[ $cancels == 0 ]] || { echo "   WRONG: cancel script blackhole: a cancel got through"; bad=1; } ;;
    z57 | eof57 | fatal57 | untyped | bigrow)
      # our cancel went out once and the ErrorResponse that answered it ended the sending (nothing is sent after one is read)
      [[ $cancels == 1 && $keys == 1 ]] || { echo "   WRONG: cancel script $mode: $cancels cancels arrived, exactly 1 is due"; bad=1; } ;;
    deaf) [[ $cancels == 0 ]] || { echo "   WRONG: cancel script deaf: $cancels cancels arrived, none is due (the flight was not sent whole)"; bad=1; } ;;
    ignore)
      # the pauses 50, 100, 200, 400 ms: about 5 cancels in 800 ms (a constant pause of 50 ms would send about 16)
      [[ $cancels -ge 4 && $cancels -le 7 && $keys == $cancels ]] || { echo "   WRONG: cancel script ignore: $cancels cancels in the grace time of 800 ms, 4 to 7 are due"; bad=1; } ;;
    bigcancel | closelisten)
      # not judged by a clock: the number of cancels that arrive. The first one is enough: the answer to it is read on, nothing is sent again that nothing needs
      [[ $cancels == 1 && $keys == 1 ]] || { echo "   WRONG: cancel script $mode: $cancels cancels arrived, exactly 1 is due"; bad=1; } ;;
    lateA | lateB | srv57)
      # three that fill the cache, the one that is answered with a failure, the next call: five. A sixth is the statement sent again
      [[ $queries == 5 ]] || { echo "   WRONG: cancel script $mode: $queries queries (5 are due: the statement was sent again)"; bad=1; } ;;
    bind57 | bind57s)
      # three that fill the cache, the hit that the cancel struck, and the next call: a hit again (no Parse in front of its Bind: the 57014 says nothing of the entry); bind57 then runs a new text three times: its Parse carries no number
      want=5
      [[ $mode == bind57 ]] && want=8
      [[ $cancels -ge 1 && $queries == $want ]] || { echo "   WRONG: cancel script $mode: $cancels cancels, $queries queries ($want are due)"; bad=1; }
      [[ $(grep -a '^messages ' "$lg" | sed -n 5p) == "messages BDES" ]] || { echo "   WRONG: cancel script $mode: the call after the 57014 at Bind was not a hit: $(grep -a '^messages ' "$lg" | sed -n 5p)"; bad=1; }
      [[ $(grep -a '^parse ' "$lg" | grep -ac -- '-- r') == 0 ]] || { echo "   WRONG: cancel script $mode: a Parse carries a text number after the 57014: the next text was made a new one"; bad=1; } ;;
    repeat)
      [[ $cancels -ge 1 && $queries == 5 ]] || { echo "   WRONG: cancel script repeat: $cancels cancels, $queries queries (5 are due: three that fill the cache, the one that struck, the next call): the statement was sent again, or not cancelled"; bad=1; } ;;
    *)
      [[ $cancels -ge 1 && $keys == $cancels ]] || { echo "   WRONG: cancel script $mode: $cancels cancels, $keys with the right process and key"; bad=1; } ;;
  esac
  echo "   cancel script $mode: the server saw $cancels cancels ($keys with the process and the key it gave), $queries queries"
  sp=$((sp + 1))
done
# A client that waits in PgBouncer's queue (a pool of 1 that another session holds): the cancel does nothing, the statement runs later
pb=$(mktemp -d)
printf '"postgres" ""\n' > "$pb/users"
{ echo "[databases]"; echo "postgres = host=127.0.0.1 port=$PGPORT"; echo "[pgbouncer]"; echo "listen_addr = 127.0.0.1"; echo "listen_port = 6731"; echo "unix_socket_dir ="
  echo "auth_type = trust"; echo "auth_file = $pb/users"; echo "pool_mode = transaction"; echo "default_pool_size = 1"; echo "reserve_pool_size = 0"; echo "max_client_conn = 100"
  echo "logfile = $pb/pb.log"; echo "pidfile = $pb/pb.pid"; } > "$pb/pb.ini"
psql -X -q -h 127.0.0.1 -p "$PGPORT" -U postgres -d postgres -c "CREATE TABLE cancel_q (x int8)" > /dev/null 2>&1
"${PGBOUNCER:-pgbouncer}" -q -d "$pb/pb.ini" > /dev/null 2>&1
for _ in $(seq 100); do pg_isready -q -h 127.0.0.1 -p 6731 && break; sleep 0.1; done
for what in queued late; do
  hold=30; [[ $what == late ]] && hold=1
  psql -X -q -h 127.0.0.1 -p 6731 -U postgres -d postgres -c "BEGIN; SELECT pg_sleep($hold); COMMIT" > /dev/null 2>&1 &
  h=$!
  # the holder has the pool's one connection when its own pg_sleep runs, not after a time (the one of the case before sleeps on at the server after its client is gone)
  for _ in $(seq 400); do
    [[ $(psql -X -At -h 127.0.0.1 -p "$PGPORT" -U postgres -d postgres -c "SELECT count(*) FROM pg_stat_activity WHERE state = 'active' AND query LIKE 'BEGIN; SELECT pg_sleep($hold);%' AND pid <> pg_backend_pid()") == 1 ]] && break
    sleep 0.05
  done
  tmo 60 "$bin" pooled 6731 $what > "$out/cancel.pooled.$what.log" 2>&1 < /dev/null || bad=1
  grep -a '^cancel' "$out/cancel.pooled.$what.log" | sed 's/^/   /'
  [[ $(grep -ac "^cancel pooled $what: .*: ok$" "$out/cancel.pooled.$what.log") == 1 ]] || { echo "   WRONG: cancel pooled $what: no line of ok"; bad=1; }
  kill $h 2> /dev/null; wait $h 2> /dev/null
  sleep 0.3
done
[[ $(psql -X -At -h 127.0.0.1 -p "$PGPORT" -U postgres -d postgres -c "SELECT count(*) FROM cancel_q") == 1 ]] || { echo "   WRONG: cancel pooled: the statement that waited in the queue should have run once, in the case 'late'"; bad=1; }
kill -9 "$(cat "$pb/pb.pid" 2> /dev/null)" 2> /dev/null
rm -rf "$pb"
# 1,000 strikes: the descriptors of the process
"$bin" strikes 1000 > "$out/cancel.strikes.log" 2>&1 < /dev/null &
pid=$!
seen=()
for _ in $(seq 3000); do
  [[ -d /proc/$pid/fd ]] || break
  n=$(ls /proc/$pid/fd 2> /dev/null | wc -l)
  [[ $n -gt 0 ]] || break
  seen+=("$n")
  sleep 0.05
done
wait $pid || bad=1
grep -a '^cancel' "$out/cancel.strikes.log" | sed 's/^/   /'
[[ $(grep -ac '^cancel: 1000 strikes in a row: 0 wrong.*: ok$' "$out/cancel.strikes.log") == 1 ]] || { echo "   WRONG: cancel: the 1,000 strikes have no line of ok"; bad=1; }
# the most of the first quarter of the samples against the most of the last one: the first samples can be from before the program has its own descriptors (4, then 6, then up to 11 with a cancel under way), so the least says nothing.
# A descriptor that is not closed at one strike in a hundred adds more than 7 between the two
k=${#seen[@]}; q=$((k / 4)); early=0; late=0
for ((i = 0; i < q; i++)); do
  [[ ${seen[i]} -gt $early ]] && early=${seen[i]}
  [[ ${seen[k - 1 - i]} -gt $late ]] && late=${seen[k - 1 - i]}
done
echo "   cancel: descriptors of the process during 1,000 strikes: $k samples, most in the first quarter $early, in the last $late"
[[ $q -ge 5 && $late -gt 0 && $late -le $((early + 4)) && $late -le 20 ]] || { echo "   WRONG: cancel: the descriptors grew, or there are too few samples ($k samples, $early to $late)"; bad=1; }
[[ $bad == 0 ]] || exit 1
exit 0
