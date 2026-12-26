#!/usr/bin/env bash
# single cases for the defects that were planted in a build, and alive() on a connection whose session ended, finish() after
# transaction() returned false, a lost ROLLBACK after an old series. What it prints is compared with tests/seriesal/expected.txt (written from a run that I READ line by line; each line says what is right in
# tests/seriesal/README.txt). tests/seriesal.sh BINARY, inside tests/pg.sh.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bin=$1
dir=$(dirname "$0")
out=$(dirname "$bin")
bad=0
fi=$((PGPORT + 300))
perl "$dir/seriesfp/fi.pl" $fi "$PGPORT" > /dev/null 2>&1 &
c=$!
"$dir/waitport.sh" $fi $c || exit 1
tmo ${AL_LIMIT:-120} "$bin" $fi > "$out/seriesal.log" 2>&1 < /dev/null || bad=1
if [[ -n ${AL_WRITE:-} ]]; then cat "$out/seriesal.log"; fi
n=$(grep -ac '^[123] ' "$out/seriesal.log")
if diff <(grep -a '^[123] ' "$out/seriesal.log") "$dir/seriesal/expected.txt" > "$out/seriesal.diff" 2>&1; then
  echo "   seriesal: $n lines, all as expected"
else
  echo "   seriesal: $n lines, DIFFERENT from the expected ones:"; head -8 "$out/seriesal.diff" | cut -c1-400 | sed 's/^/   /'; bad=1
fi
kill $c 2> /dev/null
[[ $bad == 0 ]] || exit 1
