#!/usr/bin/env bash
# tests/seriesrq: a first statement whose answer is many MB of rows, then 59 statements with a parameter of 30,000 bytes (hold, burst; count and mute: 2,000 with 4,000), against servers written in Perl
# (tests/seriesrq/rq.pl and rq5.pl). Modes: hold (rq5.pl: the server reads 8 KB first, like PostgreSQL, then nothing while it sends the rows, over a socket with a small receive buffer and segment size:
# 12 MB with 8 KB and 1000, 8 MB with 16 KB and 1448, values, 20 of 20 runs each); count (rq.pl: the server reads all the time and says how many bytes of requests came before the first
# statement ended: 2,000 statements of 4,000 bytes, 8 MB, bounded by the window of 1,016 statements, about 4.2 MB, and by nothing else, a send never waits); burst (rq.pl: 48 MB with a pause after each 64 rows, so that the program finds the socket empty
# between the bursts and must wait for it to be readable as well as writable); mute (it answers nothing until the program has ended). Pipeline and batch. tests/seriesrq.sh BINARY (no PostgreSQL server is used).
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bad=0
bin=$1
dir=$(dirname "$0")
out=$(dirname "$bin")
gone() { "$dir/gone.sh" "$@" || { echo "   WRONG: a process of this suite is still there after it was stopped: $*"; bad=1; }; }
P=6200
# hold: the server of rq5.pl reads 8 KB first, like PostgreSQL, then reads nothing while it sends the rows. These values are not to be made easier: 12 MB of rows with a receive buffer of 8 KB and a segment
# size of 1000 (the values of rq.pl), and 8 MB with a receive buffer of 16 KB and a segment size of 1448. 20 of 20 runs each, batch and pipeline, 10 at a time.
hold() { # MB RCVBUF MSS B
  local mb=$1 rb=$2 mss=$3 b=$4 good=0 i pids=() ports=() srvs=()
  for round in 1 2; do
    pids=(); srvs=()
    for i in $(seq 1 10); do
      P=$((P + 1)); [[ $P -lt 6300 ]] || { echo "   WRONG: seriesrq counted up to port $P, into the ports of other suites"; exit 1; }
      perl "$dir/seriesrq/rq5.pl" $P hold $mb $rb $mss > /dev/null 2>&1 < /dev/null &
      srvs+=($!)
      "$dir/waitport.sh" $P "${srvs[-1]}" || exit 1
      ( tmo 120 "$bin" $P $b 30000 > "$out/seriesrq.hold.$P.log" 2>&1 < /dev/null; echo $? > "$out/seriesrq.hold.$P.rc" ) &
      pids+=($!)
      ports+=($P)
    done
    wait "${pids[@]}"
    for s in "${srvs[@]}"; do kill $s 2> /dev/null; done
    sleep 0.3
    for s in "${srvs[@]}"; do gone "$s"; done
  done
  for p in "${ports[@]}"; do [[ $(cat "$out/seriesrq.hold.$p.rc") == 0 ]] && grep -aq "60 results" "$out/seriesrq.hold.$p.log" && good=$((good + 1)); done
  echo "   seriesrq hold batch $b: $good of 20 runs ended well ($mb MB of rows, receive buffer $rb, segment size $mss)"
  [[ $good == 20 ]] || { echo "   WRONG: seriesrq hold batch $b ($mb MB, $rb, $mss): only $good of 20 runs ended well"; bad=1; }
}
for b in 0 1; do
  hold 12 8192 1000 $b
  hold 8 16384 1448 $b
done
for m in count burst mute; do
  for b in 0 1; do
    P=$((P + 1)); [[ $P -lt 6300 ]] || { echo "   WRONG: seriesrq counted up to port $P, into the ports of other suites"; exit 1; }
    mb=12; [[ $m == hold ]] && mb=4; [[ $m == burst ]] && mb=48
    # mute: the server counts until the program has ended (a file that is written here), not for a time
    done="$out/seriesrq.$m.$b.done"; rm -f "$done"
    perl "$dir/seriesrq/rq.pl" $P $m $mb "$([[ $m == mute ]] && echo "$done")" > "$out/seriesrq.$m.$b.srv" 2>&1 < /dev/null &
    srv=$!
    "$dir/waitport.sh" $P $srv || exit 1
    tmo 170 "$bin" $P $b 4000 2000 $([[ $m == mute ]] && echo 3000) > "$out/seriesrq.$m.$b.log" 2>&1 < /dev/null
    rc=$?
    : > "$done"
    sleep 0.4
    gone "$srv"
    n=$(grep -a -o '[0-9]* bytes' "$out/seriesrq.$m.$b.srv" | head -1 | cut -d' ' -f1)
    echo "   seriesrq $m batch $b: exit $rc, $(tail -1 "$out/seriesrq.$m.$b.log" | cut -c1-120); requests that came: ${n:-none}"
    case $m in
      count | mute) [[ $m == mute && ${n:-0} -lt 2000000 ]] && { echo "   WRONG: seriesrq mute batch $b: only ${n:-0} bytes of requests came before the program ended (VACUOUS: the window was not filled)"; bad=1; }
        [[ -n $n && $n -lt 6000000 ]] || { echo "   WRONG: seriesrq $m batch $b: $n bytes of requests came, over 6000000 (the window is about 4.2 MB of the 8 MB)"; bad=1; } ;;
      burst) [[ $rc == 0 ]] || { echo "   WRONG: seriesrq $m batch $b: the series did not end well"; bad=1; } ;;
    esac
  done
done
[[ $bad == 0 ]] || exit 1
