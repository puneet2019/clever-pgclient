#!/usr/bin/env bash
# The random model of batches and pipelines (tests/seriesmodel), the cache off and on, five seeds each. tests/seriesmodel.sh BINARY, inside tests/pg.sh.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bin=$1
out=$(dirname "$bin")
bad=0
for c in 0 3; do
  for seed in 1 2 3 4 5; do
    CPG_CACHE=$c tmo 200 "$bin" $seed 120 > "$out/seriesmodel.$c.$seed.log" 2>&1 || bad=1
    echo "   seriesmodel cache $c seed $seed: $(tail -1 "$out/seriesmodel.$c.$seed.log")"
    grep -a '^WRONG' "$out/seriesmodel.$c.$seed.log" | head -2
  done
done
# once over a socket that looks like a real network (tests/kill/cut.pl, CUT_SMALL=1, only forwarding): the pieces wait in `out` whenever the kernel takes no more
CUT_SMALL=1 perl "$(dirname "$0")/kill/cut.pl" 6193 "$PGPORT" > /dev/null 2>&1 &
cutter=$!
"$(dirname "$0")/waitport.sh" 6193 $cutter || exit 1
CPG_VIA=6193 CPG_CACHE=3 tmo 300 "$bin" 1 120 > "$out/seriesmodel.small.log" 2>&1 || bad=1
echo "   seriesmodel small socket cache 3 seed 1: $(tail -1 "$out/seriesmodel.small.log")"
grep -a '^WRONG' "$out/seriesmodel.small.log" | head -2
"$(dirname "$0")/gone.sh" "$cutter" || { echo "   WRONG: the cutter is still there"; bad=1; }
exit $bad
