#!/usr/bin/env bash
# A pipeline or batch whose large rest waits, then the session ends (a FATAL from pg_terminate_backend, or a COPY that the client refuses): time and
# words of every exit. With the wall at 3 or 20 million turns a loop that spins without progress takes seconds; the real wall (100,000 turns) ends it in 33 ms and nobody sees it, so this runs inside tests/serieswall.sh (the copy
# with the raised wall). Every call is quick (the control 4 to 6 ms): none may take 1 s or more. tests/seriesf1.sh BINARY, inside tests/pg.sh.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bin=$1
out=$(dirname "$bin")
bad=0
tmo 280 "$bin" > "$out/seriesf1.log" 2>&1 < /dev/null || bad=1
n=$(grep -ac '^case ' "$out/seriesf1.log")
slow=$(grep -a '^case ' "$out/seriesf1.log" | grep -aoE ' in [0-9]+ ms' | awk '$2 >= 1000' | wc -l | tr -d ' ')
echo "   seriesf1: $n cases, $slow calls of 1 s or more"
grep -a '^case ' "$out/seriesf1.log" | awk '{ if (match($0, / in [0-9]+ ms/)) print }' | grep -aE ' in [0-9]{4,} ms' | head -4 | cut -c1-300 | sed 's/^/   SLOW /'
[[ $n == 35 && $slow == 0 ]] || bad=1
[[ $bad == 0 ]] || exit 1
