#!/usr/bin/env bash
# A series over a socket that looks like a real network (tests/seriesnet): the scripted server tests/seriesnet/srvn.pl sets TCP_MAXSEG 536 and a receive buffer of 4096 on its LISTENING socket before listen().
# On the loopback the segment size is about 64 KB, the client's send buffer starts at megabytes and the requests never block a send; here it starts at tens of KB and a send blocks. The same program as
# seriesrq (60 statements of which the first has the long answer, the others carry 30,000 bytes) against three servers:
#   hold   the server reads nothing while it writes 600 KB of rows (more than the client's socket holds, less than maxMessage): a client that waits for writable alone hangs to its deadline, the
#          right one reads the rows into its own buffer while it sends, and finishes. The server samples /proc/net/tcp after its write: the client's send queue and its own receive queue
#          together hold less than 80 KB of the 90 KB of requests, so a send was blocked; a run in which none was fails as VACUOUS.
#   fatal  while the client's send is blocked the server waits 0.4 s, writes 50 rows and a FATAL in one write, and closes (the unread requests make it a reset): the results and the FATAL's own
#          reason are reported, not "the connection ended".
#   quiet  every statement has an answer of 300 KB and the requests are 8,000 bytes, 20 of them, maxMessage 1 MB: a send of a series never waits and never reads, so the answers that the program has not
#          read yet cannot pile up: 20 of 20 runs end well, also when the program takes 1 ms for each row (slowread), when maxMessage is 64 KB (peak: the receive buffer holds one message in the
#          making and one receive, whatever the answers add up to) and with a statement of 20 MB in the middle, with and without big answers before it (big).
# Pipeline and batch. tests/seriesnet.sh BINARY (the program of tests/seriesrq; no PostgreSQL server is used).
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bad=0
bin=$1
dir=$(dirname "$0")
out=$(dirname "$bin")
gone() { "$dir/gone.sh" "$@" || { echo "   WRONG: a process of this suite is still there after it was stopped: $*"; bad=1; }; }
P=6300
EXTRA='15000 1048576 0 0'  # the time limit (ms), maxMessage, ms per row read, the place of a 20 MB parameter
run() { # MODE ROWS PAD COUNT BATCH
  local m=$1 rows=$2 pad=$3 cnt=$4 b=$5
  P=$((P + 1)); [[ $P -lt 6391 ]] || { echo "   WRONG: seriesnet counted up to port $P, into the ports of other suites"; exit 1; }
  perl "$dir/seriesnet/srvn.pl" $P $m $rows > "$out/seriesnet.$m.$b.srv" 2>&1 < /dev/null &
  local srv=$!
  "$dir/waitport.sh" $P $srv || exit 1
  tmo 150 "$bin" $P $b $pad $cnt $EXTRA > "$out/seriesnet.$m.$b.log" 2>&1 < /dev/null
  rc=$?
  sleep 0.3
  gone "$srv"
  line=$(tail -1 "$out/seriesnet.$m.$b.log" | cut -c1-200)
  echo "   seriesnet $m batch $b: exit $rc, $line"
}
for b in 0 1; do
  run hold 600 30000 60 $b
  ev=$(grep -a '^blocked:' "$out/seriesnet.hold.$b.srv" | head -1)
  echo "   seriesnet hold batch $b: $ev"
  tx=$(sed -n 's/.*send queue at most \([0-9]*\) bytes.*receive queue at most \([0-9]*\).*/\1 \2/p' <<< "$ev")
  [[ -n $tx ]] || { echo "   WRONG: seriesnet hold batch $b: no evidence from the server"; bad=1; }
  absorbed=$(( ${tx% *} + ${tx#* } ))
  { [[ -n $tx && $absorbed -gt 0 && $absorbed -lt 80000 ]]; } || { echo "   WRONG: seriesnet hold batch $b: VACUOUS: no send was blocked (the kernel took $absorbed bytes while the server did not read)"; bad=1; }
  [[ $rc == 0 && $line == *"60 results, 600 rows, ok true"* ]] || { echo "   WRONG: seriesnet hold batch $b: the series did not end well"; bad=1; }
done
for b in 0 1; do
  run fatal 50 30000 60 $b
  [[ $line == *"50 rows, ok false"* && $line == *57P01* ]] || { echo "   WRONG: seriesnet fatal batch $b: the rows and the FATAL's own reason were not reported"; bad=1; }
done
# quiet: 20 statements of 8,000 bytes whose answers are 300 KB each, maxMessage 1 MB: a send never waits and never reads, so the answers that the program has not read yet cannot pile up. 20 of 20, no statistics
for b in 0 1; do
  good=0
  for i in $(seq 1 20); do
    run quiet 300 8000 20 $b > /dev/null
    [[ $line == *"20 results, 6000 rows, ok true"* ]] && good=$((good + 1))
  done
  echo "   seriesnet quiet batch $b: exit $rc, $good of 20 runs ended well (last: $line)"
  [[ $good == 20 ]] || { echo "   WRONG: seriesnet quiet batch $b: only $good of 20 runs ended well"; bad=1; }
done
# the program takes 1 ms for each row it reads (6,000 rows): the server's answers wait in the kernel, the rest of the piece goes out meanwhile
for b in 0 1; do
  EXTRA='60000 1048576 1 0' run quiet 300 8000 20 $b > /dev/null
  echo "   seriesnet slowread batch $b: exit $rc, $line"
  [[ $line == *"20 results, 6000 rows, ok true"* ]] || { echo "   WRONG: seriesnet slowread batch $b: the series did not end well"; bad=1; }
done
# the receive buffer holds one message in the making and one receive, whatever the answers add up to: maxMessage 64 KB (a row is 1 KB) with 6 MB of answers
for b in 0 1; do
  EXTRA='60000 65536 0 0' run quiet 300 8000 20 $b > /dev/null
  echo "   seriesnet peak batch $b: maxMessage 65536, $line"
  [[ $line == *"20 results, 6000 rows, ok true"* ]] || { echo "   WRONG: seriesnet peak batch $b: the receive buffer grew over 64 KB although no message did"; bad=1; }
done
# a statement with a parameter of 20 MB in the middle (the 10th of 20), with and without big answers before it
for b in 0 1; do
  for rows in 0 300; do
    EXTRA='40000 1048576 0 10' run quiet $rows 8000 20 $b > /dev/null
    echo "   seriesnet big batch $b rows $rows: exit $rc, $line"
    [[ $line == *"20 results, $((rows * 20)) rows, ok true"* ]] || { echo "   WRONG: seriesnet big batch $b rows $rows: the series did not end well"; bad=1; }
  done
done
[[ $bad == 0 ]] || exit 1
