#!/usr/bin/env bash
# The time of a lookup by key with and without the statement cache: tests/cachebench.sh BINARY [ROUNDS] [LOOKUPS], inside
# tests/pg.sh. Paired rounds in changing order (about a minute); the figure is the median of the ratios cache / no cache round by round.
# Exits 1 if the cache is not faster (the ratio is over 0.95) or a value is wrong. Prints both medians in nanoseconds a lookup.
set -uo pipefail
bin=$1 rounds=${2:-7} lookups=${3:-20000}
psql -X -q -h 127.0.0.1 -p "$PGPORT" -U postgres > /dev/null << 'SQL'
CREATE TABLE kv (k int8 PRIMARY KEY, v int8);
INSERT INTO kv SELECT g, g * 3 FROM generate_series(0, 999) g;
SQL
none=() cached=() ratios=()
for r in $(seq "$rounds"); do
  if (( r % 2 )); then order=(0 256); else order=(256 0); fi
  declare -A got=()
  for n in "${order[@]}"; do
    line=$(timeout 100 "$bin" "$PGPORT" "$n" "$lookups") || { echo "WRONG: $line"; exit 1; }
    got[$n]=${line%% *}
  done
  none+=("${got[0]}")
  cached+=("${got[256]}")
  ratios+=("$(awk -v a="${got[256]}" -v b="${got[0]}" 'BEGIN { printf "%.3f", a / b }')")
  echo "round $r: no cache ${got[0]} ns, cache ${got[256]} ns, ratio ${ratios[-1]}"
done
med() { printf '%s\n' "$@" | sort -g | awk '{ a[NR] = $1 } END { print a[int((NR + 1) / 2)] }'; }
mn=$(med "${none[@]}") mc=$(med "${cached[@]}") mr=$(med "${ratios[@]}")
echo "a lookup by key: $mn ns without the cache, $mc ns with it (medians of $rounds rounds of $lookups); median of the paired ratios $mr"
awk -v r="$mr" 'BEGIN { exit !(r > 0 && r <= 0.95) }' || { echo "FAIL: the cache is not faster (ratio $mr, limit 0.95)"; exit 1; }
