#!/usr/bin/env bash
# the low finding of the wall: an ErrorResponse read WITHOUT its ReadyForQuery, then the end of the session with a FATAL of its own (the proxy of tests/seriesfp/fi.pl, mode f): the failure of every call of a batch and of a
# pipeline (nextResult, finish, exec, close, rollback), with its place, against tests/serieslow/expected.txt. The place of a loss behind an error that was read belongs to the NEXT statement: by reading (badMessage and the FATAL
# call serErrorAnswered before they name a place); no program that the proxy can drive shows it (the lines are the same before and after the repair: the error of statement 0 speaks for the series). tests/serieslow.sh BINARY, inside tests/pg.sh.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bin=$1
dir=$(dirname "$0")
out=$(dirname "$bin")
bad=0
perl "$dir/seriesfp/fi.pl" 6397 "$PGPORT" > /dev/null 2>&1 &
c=$!
"$dir/waitport.sh" 6397 "$c" || exit 1
tmo 60 "$bin" 6397 > "$out/serieslow.log" 2>&1 < /dev/null || bad=1
grep -a '^kind\|^low:' "$out/serieslow.log" | cut -c1-2000 > "$out/serieslow.lines"
diff "$out/serieslow.lines" "$dir/serieslow/expected.txt" > "$out/serieslow.diff" 2>&1 || { bad=1; head -6 "$out/serieslow.diff" | cut -c1-400 | sed 's/^/   WRONG /'; }
echo "   serieslow: $(grep -ac '^kind' "$out/serieslow.lines") cases, $([[ $bad == 0 ]] && echo 'as expected' || echo 'DIFFERENT')"
kill $c 2> /dev/null
[[ $bad == 0 ]] || exit 1
