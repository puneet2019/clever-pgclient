#!/usr/bin/env bash
# Single cases, 96 combinations of the second section among them: a BEGIN that fails (the proxy px.pl changes the K-th BEGIN to
# BEGIX) and the series led out; close() while the last result is open; a float taken for text together with a failure of the server and more than a window behind it; finish() with an unseen failure of another kind; PREPARE
# TRANSACTION with a name that exists; an old series and close() in a transaction; the connection ends while a large piece waits. A line tagged BAD, HIDDEN or EMPTY is a failure. tests/seriesdc.sh BINARY, inside tests/pg.sh.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bin=$1
dir=$(dirname "$0")
out=$(dirname "$bin")
bad=0
perl "$dir/seriesdc/px.pl" 6391 "$PGPORT" > /dev/null 2>&1 &
c=$!
"$dir/waitport.sh" 6391 $c || exit 1
tmo 280 "$bin" 6391 > "$out/seriesdc.log" 2>&1 < /dev/null || bad=1
# not counted: commit() that was REFUSED because the series is still open (Busy: that call did not run, the series goes on and its own finish() speaks for it; the same exception as seriesnu)
n=$(grep -a '^BAD\|^HIDDEN\|^EMPTY\| HIDDEN$' "$out/seriesdc.log" | grep -avc 'way 3 commit(): false \[busy:')
e=$(grep -ac "the BEGIN of begin() failed" "$out/seriesdc.log")
echo "   seriesdc: $(grep -ac '^ok \|^BAD\|^HIDDEN\|^EMPTY' "$out/seriesdc.log") tagged lines, $n BAD, HIDDEN or EMPTY; sections: $(grep -ac '^== [0-9]' "$out/seriesdc.log") of 7, end line $(grep -ac '^== end' "$out/seriesdc.log")"
grep -a '^BAD\|^HIDDEN\|^EMPTY\| HIDDEN$' "$out/seriesdc.log" | head -8 | cut -c1-300 | sed 's/^/   /'
# section 5 (the low finding): the PREPARE TRANSACTION that failed was not a BEGIN that failed
awk '/^== 5/{f=1;next} /^== 6/{f=0} f' "$out/seriesdc.log" | grep -a "BEGIN of begin() failed" | head -3 | cut -c1-300 | sed 's/^/   WRONG (section 5): /'
[[ $n == 0 ]] || bad=1
[[ $(grep -ac '^== end' "$out/seriesdc.log") == 1 ]] || bad=1
if awk '/^== 5/{f=1;next} /^== 6/{f=0} f' "$out/seriesdc.log" | grep -aq "BEGIN of begin() failed"; then bad=1; fi
"$dir/gone.sh" "$c" || { echo "   WRONG: the proxy is still there"; bad=1; }
[[ $bad == 0 ]] || exit 1
