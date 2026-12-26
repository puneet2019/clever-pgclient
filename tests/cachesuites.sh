#!/usr/bin/env bash
# The programs of other suites with the statement cache on (the answers must be the same): tests/cachesuites.sh OUT, inside tests/pg.sh
# with CPG_CACHE set. The random model with sizes 1, 2 and 3 (an entry goes at every turn), then 256; table, fixes and second.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
out=$1
bad=0
for s in 1 2 3 4; do
  c=$(( (s - 1) % 3 + 1 ))
  tmo 120 "$out/model/model" "$s" 6000 0 "$c" > "$out/cache.model.$s.log" 2>&1 || { bad=1; grep -v '^seed' "$out/cache.model.$s.log" | head -5; }
  echo "   model seed $s, $c entries: $(tail -1 "$out/cache.model.$s.log" | cut -c1-100)"
done
tmo 120 "$out/model/model" 5 4000 0 256 > "$out/cache.model.5.log" 2>&1 || { bad=1; grep -v '^seed' "$out/cache.model.5.log" | head -5; }
echo "   model seed 5, 256 entries: $(tail -1 "$out/cache.model.5.log" | cut -c1-100)"
tmo 100 "$out/table/table" > "$out/cache.table.log" 2>&1 || { bad=1; grep -v '^ok ' "$out/cache.table.log" | head -5; }
echo "   table: $(tail -1 "$out/cache.table.log")"
tmo 200 "$out/fixes/fixes" all > "$out/cache.fixes.log" 2>&1 || { bad=1; grep -v '^ok ' "$out/cache.fixes.log" | head -5; }
echo "   fixes: $(tail -1 "$out/cache.fixes.log")"
tmo 200 "$out/second/second" > "$out/cache.second.log" 2>&1 || { bad=1; grep -v '^ok ' "$out/cache.second.log" | head -5; }
echo "   second: $(tail -1 "$out/cache.second.log")"
exit $bad
