#!/usr/bin/env bash
# The bytes on the wire without any series (tests/bytes): tests/bytes.sh BINARY OUTDIR: the program of tests/bytes runs against the dumping server srv9.pl with the cache off and
# on. The program must end with exit 0 and say that its calls were ok; the dump must have the number of messages that is kept here, and must be the same as the dump kept in
# tests/bytes/dump0.txt and dump4.txt (made by a reference build without series: with no series used, the bytes on the wire are the same). A program that sends nothing and fails
# fails here.
set -uo pipefail
bad=0
gone() { "$(dirname "$0")/gone.sh" "$@" || { echo "   WRONG: a process of this suite is still there after it was stopped: $*"; bad=1; }; }
bin=$1
dir=$(dirname "$0")
out=${2:-$(dirname "$bin")}
for c in 0 4; do
  port=$((5850 + c))
  perl "$dir/bytes/srv9.pl" $port > "$out/bytes.dump$c" 2> "$out/bytes.err$c" < /dev/null &
  srv=$!
  "$dir/waitport.sh" $port $srv || exit 1
  timeout 60 "$bin" $port $c > "$out/bytes.run$c" 2>&1 < /dev/null
  rc=$?
  sleep 0.5
  gone "$srv"
  n=$(wc -l < "$out/bytes.dump$c" | tr -d ' ')
  want=$(wc -l < "$dir/bytes/dump$c.txt" | tr -d ' ')
  echo "   bytes (cache $c): $(tail -1 "$out/bytes.run$c"), $n messages [exit $rc]"
  [[ $rc == 0 ]] || { echo "   WRONG: bytes cache $c: the program exited $rc"; bad=1; }
  grep -q '^[0-9][0-9]* calls ok$' "$out/bytes.run$c" || { echo "   WRONG: bytes cache $c: the program did not say that its calls were ok"; bad=1; }
  [[ $n -ge 100 && $n == "$want" ]] || { echo "   WRONG: bytes cache $c: $n messages, the kept dump has $want"; bad=1; }
  cmp -s "$out/bytes.dump$c" "$dir/bytes/dump$c.txt" || { echo "   WRONG: bytes cache $c: the dump differs from the kept one (tests/bytes/dump$c.txt):"; diff "$out/bytes.dump$c" "$dir/bytes/dump$c.txt" | head -10; bad=1; }
done
exit $bad
