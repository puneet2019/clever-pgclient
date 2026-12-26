#!/usr/bin/env bash
# tests/seriesmx: random mixes of single statements, prepare(), batches, pipelines and scripts on a connection with the cache, the same calls on one without it, each on a
# schema of its own; every answer (rows as text, the tag's count, the failure's SQLSTATE and place) is compared. DDL that changes a column's type, SET search_path, DISCARD ALL and DEALLOCATE ALL inside a
# series, uncached(), failures, series read half and led out by finish() or skip(). A refusal 0A000 or 26000 on the cached side inside a series is allowed (a series is not repeated). Three cache sizes, two
# seeds, 400 rounds each. tests/seriesmx.sh BINARY, inside tests/pg.sh.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bin=$1
out=$(dirname "$bin")
bad=0
for c in 2 8 256; do
  for s in 1 2; do
    tmo 200 "$bin" $c$s 400 $c > "$out/seriesmx.$c.$s.log" 2>&1 < /dev/null || bad=1
    echo "   $(tail -1 "$out/seriesmx.$c.$s.log")"
    grep -a '^WRONG' "$out/seriesmx.$c.$s.log" | head -2 | cut -c1-300
  done
done
exit $bad
