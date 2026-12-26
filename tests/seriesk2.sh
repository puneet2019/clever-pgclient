#!/usr/bin/env bash
# random test:  50 kinds of statement, 1 to 166 of them, 11 contexts, half of the rounds without err() between the
# results; modes 0 (no cut), c (cut to the server), s (cut to the client), n (the server session killed 0.2 to 5 ms after the first byte). tests/seriesk2.sh BINARY ROUNDS SEED.. inside tests/pg.sh.
# HIDDEN (a row behind "failure, mayHaveRun false"), HIDDENRB (the same after rollback()) and a wrong isRetryable() must be 0; the needless trues are printed for each mode, kind and seed.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bin=$1; rounds=$2; shift 2
dir=$(dirname "$0")
out=$(dirname "$bin")
bad=0
cp=$((PGPORT + 200))
perl "$dir/kill/cut.pl" $cp "$PGPORT" > /dev/null 2>&1 &
c=$!
"$dir/waitport.sh" $cp $c || exit 1
t0=$SECONDS
for s in "$@"; do
  for m in 0 c s n; do
    tmo ${K2_LIMIT:-700} "$bin" $s $rounds $cp $m > "$out/seriesk2.$s.$m.log" 2>&1 < /dev/null
    rc=$?
    echo "   seriesk2 mode $m: $(grep -a '^seed' "$out/seriesk2.$s.$m.log" | cut -c1-230)"
    grep -a '^  kind' "$out/seriesk2.$s.$m.log" | sed 's/^/   seriesk2 mode '$m' seed '$s':/' | cut -c1-200
    grep -a '^HIDDEN\|^RETRY\|^HIDDENRB' "$out/seriesk2.$s.$m.log" | head -3 | cut -c1-300 | sed 's/^/   /'
    [[ $rc == 0 ]] || bad=1
  done
done
echo "   seriesk2: $# seeds, $rounds rounds for each mode, $((SECONDS - t0)) s"
"$dir/gone.sh" "$c" || { echo "   WRONG: the cut proxy is still there"; bad=1; }
[[ $bad == 0 ]] || exit 1
