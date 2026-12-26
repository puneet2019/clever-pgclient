#!/usr/bin/env bash
# a start refused because of an unseen failure that is only a counter (a getter that did not fit), a failure of ours of another
# kind (setTimeout(0)), or the server's: err(), then finish(), nextResult() or endResult(): never false with ok() true and an empty err(). tests/seriesrf.sh BINARY, inside tests/pg.sh.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bin=$1
out=$(dirname "$bin")
bad=0
tmo 60 "$bin" > "$out/seriesrf.log" 2>&1 < /dev/null || bad=1
echo "   seriesrf: $(grep -ac '^ok ' "$out/seriesrf.log") cases ok, $(grep -ac '^EMPTY ' "$out/seriesrf.log") EMPTY"
grep -a '^EMPTY' "$out/seriesrf.log" | head -5 | cut -c1-400 | sed 's/^/   /'
[[ $(grep -ac '^ok \|^EMPTY ' "$out/seriesrf.log") == 27 ]] || bad=1
grep -aq '^EMPTY ' "$out/seriesrf.log" && bad=1
[[ $bad == 0 ]] || exit 1
