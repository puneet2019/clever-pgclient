#!/usr/bin/env bash
# No deadlock at any size (tests/seriesx): tests/seriesx.sh BINARY, inside tests/pg.sh. Sizes 1 to 100,000, answers larger than the receive
# buffer, 100 KB parameters, a program that stops reading, a batch that fails in an early piece while later pieces are sent, and a server that says nothing.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bin=$1
dir=$(dirname "$0")
out=$(dirname "$bin")
bad=0
gone() { "$(dirname "$0")/gone.sh" "$@" || { echo "   WRONG: a process of this suite is still there after it was stopped: $*"; bad=1; }; }
run() { # NAME ARG..
  local name=$1
  shift
  tmo 300 "$bin" "$@" > "$out/seriesx.$name.log" 2>&1 || bad=1
  echo "   seriesx $name: $(tail -1 "$out/seriesx.$name.log") $(grep -a '^WRONG' "$out/seriesx.$name.log" | head -2 | cut -c1-200)"
}
for n in 1 10 100 1000 100000; do run "sizes$n" sizes $n; done
run bigrows bigrows
run reqlimit-pipeline reqlimit pipeline
run reqlimit-batch reqlimit batch
run stop stop
run skip skip
# a failure in an early piece while later pieces are sent: the scripted server srv7.pl, in batch and in pipeline mode
for m in batch pipeline; do
  port=$((5845 + $( [ $m = pipeline ] && echo 1 || echo 0 )))
  perl "$dir/seriesx/srv7.pl" $port $m > "$out/seriesx.srv7.$m.trace" 2>&1 &
  srv=$!
  "$dir/waitport.sh" $port $srv || exit 1
  tmo 120 "$bin" piece5 $port $m > "$out/seriesx.piece5.$m.log" 2>&1 || bad=1
  echo "   seriesx piece5 $m: $(tail -1 "$out/seriesx.piece5.$m.log") $(grep -a '^WRONG' "$out/seriesx.piece5.$m.log" | head -2 | cut -c1-250)"
  gone "$srv"
done
# a FATAL and the end of the connection while later pieces are sent, and a BEGIN that fails in a pipeline
for m in fatal fatalrst beginfail eof3 eof3err eof3part eof2; do
  port=$((5847 + $( [ $m = fatal ] && echo 0 || ( [ $m = beginfail ] && echo 1 || ( [ $m = eof3 ] && echo 2 || ( [ $m = eof3err ] && echo 3 || ( [ $m = fatalrst ] && echo 4 || ( [ $m = eof3part ] && echo 6 || echo 5 ) ) ) ) ) )))
  perl "$dir/seriesx/srv7.pl" $port $m > "$out/seriesx.srv7.$m.trace" 2>&1 &
  srv=$!
  "$dir/waitport.sh" $port $srv || exit 1
  tmo 120 "$bin" $m $port > "$out/seriesx.$m.log" 2>&1 || bad=1
  echo "   seriesx $m: $(tail -1 "$out/seriesx.$m.log") $(grep -a '^WRONG' "$out/seriesx.$m.log" | head -2 | cut -c1-250)"
  gone "$srv"
done
# a server that sends nothing: the scripted server of tests/cache in its silent mode
perl "$dir/cache/srv6.pl" 5840 silent > /dev/null 2>&1 &
srv=$!
"$dir/waitport.sh" 5840 $srv || exit 1
PGPORT=5840 tmo 60 "$bin" silent 5840 > "$out/seriesx.silent.log" 2>&1 || bad=1
echo "   seriesx silent: $(tail -1 "$out/seriesx.silent.log") $(grep -a '^WRONG' "$out/seriesx.silent.log" | head -2 | cut -c1-200)"
gone "$srv"
echo "   seriesx: done, bad=$bad"
exit $bad
