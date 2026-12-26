#!/usr/bin/env bash
# endResult() does not wait for a statement behind the result when the end of the result is already in the buffer. tests/seriesbuf.sh BINARY, inside tests/pg.sh.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bin=$1
out=$(dirname "$bin")
bad=0
tmo 90 "$bin" > "$out/seriesbuf.log" 2>&1 < /dev/null || bad=1
grep -a '^buf:' "$out/seriesbuf.log" | cut -c1-260 | sed 's/^/   seriesbuf: /'
grep -aq '^buf: 0 wrong' "$out/seriesbuf.log" || bad=1
[[ $bad == 0 ]] || exit 1
