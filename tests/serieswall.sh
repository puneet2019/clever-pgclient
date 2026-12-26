#!/usr/bin/env bash
# The wall made visible: the walker serieswk and f1 (seriesf1) on a COPY of the package in which the wall of the loops, NO_PROGRESS_MAX, is 20,000,000 turns instead of 100,000. A loop that turns without
# progress (the real wall ends it in 33 ms, so that nobody sees it) then takes seconds: the yardstick of serieswk names it SLOW on a quiet machine, and f1 counts every call of 1 s or more. Every mode of the walker, the
# seeds and rounds that run.sh passes; every SLOW round is printed (not the first few).
# tests/serieswall.sh ROUNDS SEEDS..: run in the package directory (inside the container). Exits 1 when the replacement did not match, or when the walker or f1 finds anything.
set -uo pipefail
rounds=$1; shift
seeds="$*"
here=$(pwd)
D=$(mktemp -d)
trap 'rm -rf "$D"' EXIT
mkdir -p "$D/pkg"
# the package without its build output; the dependencies next to it as for the other copies
tar -C "$here" --exclude=./out -cf - . | tar -C "$D/pkg" -xf -
if [[ -e /deps ]]; then ln -s /deps "$D/deps"; else ln -s "$(readlink -f "$here/../deps")" "$D/deps"; fi
sed -i 's/^internal const NO_PROGRESS_MAX: U64 = 100000u64$/internal const NO_PROGRESS_MAX: U64 = 20000000u64/' "$D/pkg/src/core.clvr"
if ! grep -q '^internal const NO_PROGRESS_MAX: U64 = 20000000u64$' "$D/pkg/src/core.clvr"; then
  echo "   WRONG: serieswall: the wall of the copy was not raised (the line of NO_PROGRESS_MAX in src/core.clvr did not match)"
  exit 1
fi
cd "$D/pkg"
clever lock --accept > /dev/null 2>&1
(cd tests/unit && clever lock --accept > /dev/null 2>&1)
bad=0
# f1: the FATAL way and the COPY way in, every exit (the walker does not reach the FATAL way)
if (cd tests/seriesf1 && clever build --no-lock --cgu 1 -o "$D/f1" > "$D/f1.build.log" 2>&1); then
  PGPORT=${WALL_PORT:-5497} bash tests/pg.sh bash tests/seriesf1.sh "$D/f1/seriesf1" > "$D/f1.log" 2>&1 || bad=1
  grep -a "seriesf1:\|SLOW" "$D/f1.log" | head -12 | cut -c1-400 | sed 's/^   seriesf1:/   serieswall f1:/'
  grep -aq "seriesf1: 35 cases, 0 calls of 1 s or more" "$D/f1.log" || bad=1
else
  head -20 "$D/f1.build.log"; bad=1
fi
# w1: a refused message or a FATAL with a large rest behind, every exit
if (cd tests/seriesw1 && clever build --no-lock --cgu 1 -o "$D/w1" > "$D/w1.build.log" 2>&1); then
  PGPORT=${WALL_PORT:-5497} bash tests/pg.sh bash tests/seriesw1.sh "$D/w1/seriesw1" > "$D/w1.log" 2>&1 || bad=1
  grep -a "seriesw1:\|SLOW" "$D/w1.log" | head -12 | cut -c1-400 | sed 's/^   seriesw1:/   serieswall w1:/'
  grep -aq "seriesw1: 40 cases, 0 calls of 1 s or more" "$D/w1.log" || bad=1
else
  head -20 "$D/w1.build.log"; bad=1
fi
rc=0
# (WALL_WK=0: the programs only, for a look at one of them)
if [[ ${WALL_WK:-1} == 1 ]]; then
  WK_ROUNDS=$rounds WK_SEEDS="$seeds" bash tests/run.sh --suite serieswk > "$D/wall.log" 2>&1
  rc=$?
else
  : > "$D/wall.log"
fi
grep -a "^   serieswk mode\|^SLOW\|STUCK\|no progress\|^FAIL" "$D/wall.log" | cut -c1-600 | head -40 | sed 's/^   serieswk mode/   serieswall mode/'
# every SLOW round of every mode, with the walk's own words of it
grep -a '^SLOW' out/test/serieswk/serieswk.*.log 2>/dev/null | sed 's/^out\/test\/serieswk\/serieswk\.//' | cut -c1-1500 | sed 's/^/   /'
if [[ $rc != 0 ]]; then bad=1; fi
if [[ $bad != 0 ]]; then
  echo "   serieswall: something spins or is slow with the wall at 20,000,000 turns (walker rc $rc)"
  exit 1
fi
echo "   serieswall: seeds $seeds, $rounds rounds, all modes, and f1: no loop spins (the wall at 20,000,000 turns, every count 0)"
