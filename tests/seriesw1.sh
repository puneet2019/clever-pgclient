#!/usr/bin/env bash
# the ways in of a loop on the phase LOSS: a refused message (COPY, a row longer than maxMessage, client_encoding) or a FATAL with a large rest behind it, every exit: none takes 1 s (tests/seriesw1/main.clvr; with the
# wall at 20,000,000 turns this is what tests/serieswall.sh runs). tests/seriesw1.sh BINARY, inside tests/pg.sh.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bin=$1
out=$(dirname "$bin")
bad=0
tmo 280 "$bin" > "$out/seriesw1.log" 2>&1 < /dev/null || bad=1
grep -a '^w1:' "$out/seriesw1.log" | sed 's/^w1:/   seriesw1:/'
grep -a '^case ' "$out/seriesw1.log" | grep -aE ' in [0-9]{4,} ms' | head -6 | cut -c1-300 | sed 's/^/   SLOW /'
grep -aq '^w1: 40 cases, 0 calls of 1 s or more' "$out/seriesw1.log" || bad=1
[[ $bad == 0 ]] || exit 1
