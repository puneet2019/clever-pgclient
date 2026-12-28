#!/usr/bin/env bash
# tests/busy.sh N CMD ARG..: runs the command beside N busy loops (processes that do nothing but compute), and stops them when the command ends; exits with the command's status.
# A suite that judges by the clock must give the same answer on a quiet machine and on this one: run `tests/busy.sh 12 tests/run.sh --suite NAME` before trusting a bound of time.
set -uo pipefail
n=$1
shift
pids=()
for _ in $(seq "$n"); do
  ( while :; do :; done ) &
  pids+=($!)
done
"$@"
st=$?
for p in "${pids[@]}"; do kill "$p" 2> /dev/null; done
wait 2> /dev/null
exit $st
