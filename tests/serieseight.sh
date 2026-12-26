#!/usr/bin/env bash
# Directed cases. What they print is compared
# with tests/serieseight/expected.txt and tests/seriesn8/expected.txt: lines that were read one by one. They kill defects planted in a build (in part C1, in part A shape 0, in n8, and
# a build in which close() does not hand out the debt). tests/serieseight.sh BINARY_E8 BINARY_N8, inside tests/pg.sh.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
e8=$1; n8=$2
dir=$(dirname "$0")
out=$(dirname "$e8")
bad=0
tmo 120 "$e8" > "$out/serieseight.log" 2>&1 < /dev/null || bad=1
tmo 120 "$n8" > "$out/seriesn8.log" 2>&1 < /dev/null || bad=1
if [[ -n ${E8_WRITE:-} ]]; then grep -a '^[AB]\|^C[12]' "$out/serieseight.log"; echo ----; grep -a '^first handle' "$out/seriesn8.log"; fi
for part in serieseight seriesn8; do
  case $part in serieseight) pat='^[ABC]' ;; *) pat='^first handle' ;; esac
  n=$(grep -ac "$pat" "$out/$part.log")
  if diff <(grep -a "$pat" "$out/$part.log") "$dir/$part/expected.txt" > "$out/$part.diff" 2>&1; then
    echo "   $part: $n lines, all as expected"
  else
    echo "   $part: $n lines, DIFFERENT from the expected ones:"; head -6 "$out/$part.diff" | cut -c1-400 | sed 's/^/   /'; bad=1
  fi
done
[[ $bad == 0 ]] || exit 1
