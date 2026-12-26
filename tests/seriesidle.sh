#!/usr/bin/env bash
# calls without a time limit that wait for the server for seconds end well and never by the wall (see tests/seriesidle/main.clvr). tests/seriesidle.sh BINARY, inside tests/pg.sh.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bin=$1
out=$(dirname "$bin")
bad=0
tmo 60 "$bin" > "$out/seriesidle.log" 2>&1 < /dev/null || bad=1
grep -a '^idle:' "$out/seriesidle.log" | cut -c1-260 | sed 's/^/   seriesidle: /'
grep -aq '^idle: 0 wrong' "$out/seriesidle.log" || bad=1
[[ $bad == 0 ]] || exit 1
