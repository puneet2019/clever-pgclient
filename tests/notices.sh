#!/usr/bin/env bash
# Notices (tests/notices): tests/notices.sh BINARY [shapes], inside tests/pg.sh. Without a mode: the cases against the real server, and the three notices of a scripted server before the first ReadyForQuery
# (tests/notices/srv.pl). With `shapes`: a series whose large rest waits behind notices (through the proxy of tests/kill/cut.pl with CUT_SMALL) and a series that the end of the session cuts: every call quick
# (tests/serieswall.sh runs this with the wall of the loops raised).
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bin=$1
mode=${2:-all}
dir=$(dirname "$0")
out=$(dirname "$bin")
bad=0
if [[ $mode == shapes ]]; then
  cut=$((PGPORT + 659))   # 6172 for PGPORT 5513 (and 6173 for 5514, 6156 under tests/serieswall.sh)
  CUT_SMALL=1 perl "$dir/kill/cut.pl" $cut "$PGPORT" > /dev/null 2>&1 &
  c=$!
  "$dir/waitport.sh" $cut "$c" || exit 1
  tmo 200 "$bin" shapes $cut > "$out/notices.shapes.log" 2>&1 < /dev/null || bad=1
  kill $c 2> /dev/null
  grep -a '^notices' "$out/notices.shapes.log" | sed 's/^/   /'
  [[ $(grep -ac '^notices shape:.*: ok$' "$out/notices.shapes.log") == 8 ]] || { echo "   WRONG: notices: the shapes: 8 lines of ok are due"; bad=1; }
  [[ $bad == 0 ]] || exit 1
  exit 0
fi
tmo 200 "$bin" all > "$out/notices.log" 2>&1 < /dev/null || bad=1
grep -a '^notices' "$out/notices.log" | sed 's/^/   /'
[[ $(grep -ac '^notices: .*: ok$' "$out/notices.log") == 11 ]] || { echo "   WRONG: notices: 11 lines of ok are due"; bad=1; }
# the login: three notices before the first ReadyForQuery
lp=6171
perl "$dir/notices/srv.pl" $lp > /dev/null 2>&1 < /dev/null &
s=$!
"$dir/waitport.sh" $lp "$s" || exit 1
tmo 60 "$bin" login $lp > "$out/notices.login.log" 2>&1 < /dev/null || bad=1
grep -a '^notices' "$out/notices.login.log" | sed 's/^/   /'
[[ $(grep -ac '^notices: three notices while logging in: .*: ok$' "$out/notices.login.log") == 1 ]] || { echo "   WRONG: notices: the login case has no line of ok"; bad=1; }
kill $s 2> /dev/null
[[ $bad == 0 ]] || exit 1
