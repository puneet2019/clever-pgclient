#!/usr/bin/env bash
# and the server's error behind a failure of the client's is not dropped: in the same statement it takes the place with the client's hint; in a later statement it waits and finish() says it (see
# tests/serieslate/main.clvr). tests/serieslate.sh BINARY, inside tests/pg.sh.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bin=$1
out=$(dirname "$bin")
bad=0
tmo 60 "$bin" > "$out/serieslate.log" 2>&1 < /dev/null || bad=1
grep -a '^late:' "$out/serieslate.log" | cut -c1-300 | sed 's/^/   serieslate: /'
grep -aq '^late: 0 wrong' "$out/serieslate.log" || bad=1
[[ $bad == 0 ]] || exit 1
