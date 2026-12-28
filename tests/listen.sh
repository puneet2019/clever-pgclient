#!/usr/bin/env bash
# LISTEN and NOTIFY (tests/listen): tests/listen.sh BINARY, inside tests/pg.sh. The cases against the real server (quoting, the room of 1 MiB, the order of notification(ms), the wake, the copy, the run in which
# 300 notifications come while every other kind of call is made) and the scripted ones (tests/cancel/srv.pl: what is refused is not sent, notifications that come with a 57014, the wait is no flight that a handle can cancel).
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bin=$1
dir=$(dirname "$0")
out=$(dirname "$bin")
bad=0
P="psql -X -q -h 127.0.0.1 -p $PGPORT -U postgres -d postgres"
# the notifiers are processes of their own (a second connection that sends while the program under test works): after the program has listened
for i in $(seq 300); do echo "SELECT pg_notify('st', '$i'); SELECT pg_sleep(0.003);"; done > "$out/listen.notifier.sql"
echo "SELECT pg_notify('st', 'end');" >> "$out/listen.notifier.sql"
for m in quoting room order moved open bytes wake stress; do
  nf=""
  # the notifier starts when the program has said that it listens (a line in its log), not after a time
  if [[ $m == wake ]]; then ( until grep -aq '^listening wk' "$out/listen.$m.log" 2> /dev/null; do sleep 0.05; done; $P -c "SELECT pg_notify('wk', 'woken')" > /dev/null 2>&1 ) & nf=$!; fi
  if [[ $m == stress ]]; then ( until grep -aq '^listening st' "$out/listen.$m.log" 2> /dev/null; do sleep 0.05; done; $P -f "$out/listen.notifier.sql" > /dev/null 2>&1 ) & nf=$!; fi
  tmo 280 "$bin" $m > "$out/listen.$m.log" 2>&1 < /dev/null || bad=1
  [[ -z $nf ]] || wait $nf 2> /dev/null || true
  grep -a '^listen' "$out/listen.$m.log" | sed 's/^/   /'
done
[[ $(cat "$out"/listen.{quoting,room,order,open,bytes,wake,stress}.log | grep -ac '^listen: .*: ok$') == 15 ]] || { echo "   WRONG: listen: 15 lines of ok are due for the real server"; bad=1; }
[[ $(cat "$out"/listen.open.log | grep -ac '^listen open: .*: ok$') == 20 ]] || { echo "   WRONG: listen open: 20 lines of ok are due"; bad=1; }
[[ $(cat "$out"/listen.moved.log | grep -ac '^listen moved: .*: ok$') == 1 ]] || { echo "   WRONG: listen moved: 1 line of ok is due"; bad=1; }
[[ $(cat "$out"/listen.bytes.log | grep -ac '^listen bytes: .*: ok$') == 1 ]] || { echo "   WRONG: listen bytes: 1 line of ok is due"; bad=1; }
sp=${LISTEN_PORT:-6780}
for kase in "notbad bad8" "poolT pool" "poolS pool" "plain refuse" "not57 single" "not57b before" "not57 batch" "not57 pipe" "not57 script" "plain handle"; do
  set -- $kase
  smode=$1
  k=$2
  lg="$out/listen.srv.$smode.$k.log"
  : > "$lg"
  perl "$dir/cancel/srv.pl" $sp $smode "$lg" > /dev/null 2>&1 < /dev/null &
  s=$!
  "$dir/waitport.sh" $sp "$s" || { bad=1; break; }
  tmo 60 "$bin" script $sp $k > "$out/listen.script.$smode.$k.log" 2>&1 < /dev/null || bad=1
  grep -a '^listen script' "$out/listen.script.$smode.$k.log" | sed "s/^/   [$smode] /"
  [[ $(grep -ac "^listen script $k: .*: ok$" "$out/listen.script.$smode.$k.log") == 1 ]] || { echo "   WRONG: listen script $smode $k: no line of ok"; bad=1; }
  "$dir/srvsync.sh" $sp "$lg" $s || bad=1
  kill $s 2> /dev/null || true
  wait $s 2> /dev/null || true
  queries=$(grep -ac '^query ' "$lg")
  cancels=$(grep -ac '^cancel$' "$lg")
  case $k in
    # nothing was sent for the refused listen (the unlisten of `pool` is one query), nothing at all for `refuse`
    pool) [[ $queries == 1 ]] || { echo "   WRONG: listen script $smode pool: $queries queries, 1 is due (the unlisten)"; bad=1; } ;;
    bad8) [[ $queries == 1 ]] || { echo "   WRONG: listen script bad8: $queries queries, 1 is due"; bad=1; } ;;
    refuse) [[ $queries == 0 ]] || { echo "   WRONG: listen script refuse: $queries queries, none is due"; bad=1; } ;;
    handle) [[ $cancels == 0 && $queries == 0 ]] || { echo "   WRONG: listen script handle: $cancels cancels and $queries queries arrived, none is due"; bad=1; } ;;
    *) [[ $cancels -ge 1 ]] || { echo "   WRONG: listen script $k: no cancel arrived"; bad=1; } ;;
  esac
  sp=$((sp + 1))
done
# the README says what the rules are (each sentence by its key words)
for w in "A new login has no LISTEN" "hold from its COMMIT" "arrive once" "63 bytes" "transaction or statement mode" "vanished" "CREATE INDEX CONCURRENTLY" "never lost in silence" "no flight" "byte for byte" "22021" "touches nothing of it" "had kept"; do
  grep -q "$w" "$dir/../README.md" || { echo "   WRONG: listen: the README does not say: $w"; bad=1; }
done
[[ $bad == 0 ]] || exit 1
exit 0
