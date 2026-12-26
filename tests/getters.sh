#!/usr/bin/env bash
# Every getter against every type, width and value (tests/getters, `gt`), against the scripted server
# tests/getters/srv5.pl: tests/getters.sh BINARY. Three clients side by side (two read only the columns that fit, one tries
# every getter on every column). No PostgreSQL is needed. Exits 1 if any value is wrong.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bin=$1
dir=$(dirname "$0")/getters
port=${GETTERS_PORT:-6499}
perl "$dir/srv5.pl" "$port" &
srv=$!
"$(dirname "$0")/waitport.sh" "$port" $srv || exit 1
pids=()
i=0
for r in "0 90 0" "90 180 0" "0 120 1"; do
  i=$((i + 1))
  # shellcheck disable=SC2086
  tmo 100 "$bin" "$port" $r > "$(dirname "$bin")/getters.$i.log" 2>&1 &
  pids+=($!)
done
bad=0
gone() { "$(dirname "$0")/gone.sh" "$@" || { echo "   WRONG: a process of this suite is still there after it was stopped: $*"; bad=1; }; }
i=0
for p in "${pids[@]}"; do
  i=$((i + 1))
  wait "$p" || bad=1
  echo "   getters $i: $(tail -1 "$(dirname "$bin")/getters.$i.log")"
  grep '^WRONG' "$(dirname "$bin")/getters.$i.log" | head -5
done
gone "$srv"
exit $bad
