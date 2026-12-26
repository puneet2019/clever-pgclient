#!/usr/bin/env bash
# A series and the transaction around it (tests/seriestx): tests/seriestx.sh BINARY, inside tests/pg.sh. `ways`: every way out of a block with a series open,
# 3 kinds x 2 sizes x 8 ways, the table compared each time; `rulings`: the single cases of the end of a block.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bin=$1
out=$(dirname "$bin")
bad=0
for m in ${TX_MODES:-ways rulings}; do
  tmo 280 "$bin" $m > "$out/seriestx.$m.log" 2>&1 || bad=1
  echo "   seriestx $m: $(tail -1 "$out/seriestx.$m.log")"
  grep -a '^WRONG' "$out/seriestx.$m.log" | head -6 | cut -c1-300
done
exit $bad
