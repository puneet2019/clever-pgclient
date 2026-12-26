#!/usr/bin/env bash
# a statement of a batch or script that has a failure of the client's (a float taken for text) AND one of the server's (a CHECK, a
# deferred constraint at the Sync): what do the reading loop, err() and finish() say, and what was kept? A line tagged "TRUE BUT NOTHING KEPT" (finish() true and the server undid everything), EMPTY or HIDDEN is a failure.
# tests/seriessw.sh BINARY, inside tests/pg.sh.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bin=$1
out=$(dirname "$bin")
bad=0
tmo 55 "$bin" > "$out/seriessw.log" 2>&1 < /dev/null || bad=1
n=$(grep -ac '^ok \|^TRUE BUT\|^EMPTY\|^HIDDEN' "$out/seriessw.log")
# not counted: way 3 (finish() true, then commit() fails): the server's failure comes at the COMMIT (a deferred constraint, or the transaction that a statement of the pipeline aborted), which commit() reports; a pipeline says it per statement
w=$(grep -a '^TRUE BUT\|^EMPTY\|^HIDDEN' "$out/seriessw.log" | grep -avc ' way 3: ')
echo "   seriessw: $n cases, $w TRUE BUT NOTHING KEPT, EMPTY or HIDDEN"
grep -a '^TRUE BUT\|^EMPTY\|^HIDDEN' "$out/seriessw.log" | head -6 | cut -c1-300 | sed 's/^/   /'
[[ $w == 0 && $n -gt 0 ]] || bad=1
[[ $bad == 0 ]] || exit 1
