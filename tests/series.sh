#!/usr/bin/env bash
# Batches, pipelines and scripts (tests/series), tests/series.sh BINARY, inside tests/pg.sh. The real server: results in order, failures at
# their place, implicit transactions, transactions, big sizes, the limit; with the cache off and on; 100,000 statements in one batch on 8 MiB.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bin=$1
out=$(dirname "$bin")
bad=0
for c in 0 3; do
  CPG_CACHE=$c tmo 300 "$bin" live > "$out/series.live$c.log" 2>&1 || bad=1
  echo "   series live (cache $c): $(tail -1 "$out/series.live$c.log")"
  grep -a "^WRONG" "$out/series.live$c.log" | head -5
done
exit $bad
