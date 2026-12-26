#!/usr/bin/env bash
# a failure of the client's at place i and one of the server's at place j, in every order, seen and unseen, with err() or without:
# what is handed out (kind, sqlstate, isRetryable(), mayHaveRun) against what was kept. Every case tagged is wrong; there must be none. tests/serieshp.sh BINARY, inside tests/pg.sh; HP_CACHE=n turns the statement cache on.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bin=$1
out=$(dirname "$bin")
bad=0
CC=${HP_CACHE:-0} tmo ${HP_LIMIT:-600} "$bin" > "$out/serieshp.log" 2>&1 < /dev/null || bad=1
echo "   $(grep -a '^hp:' "$out/serieshp.log" | sed 's/^hp:/serieshp:/' | cut -c1-200)"
grep -a ' kind ' "$out/serieshp.log" | grep -av '^ok ' | head -8 | cut -c1-600 | sed 's/^/   /'
grep -aq '^hp: [0-9]* cases, 0 tagged' "$out/serieshp.log" || bad=1
[[ $bad == 0 ]] || exit 1
