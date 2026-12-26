#!/usr/bin/env bash
# The rule of tests/bench.sh for measuring again: only when a limit (1.15 for the cursor, 2.1 for the text) lies between
# the quartiles of its ratio. Quartiles far apart but far below the limit, or both above it, are no reason to measure again.
# tests/benchrule.sh: exits 1 if a case is decided otherwise.
set -uo pipefail
b=$(dirname "$0")/bench.sh
bad=0
case_() { # EXPECTED CL CH XL XH
  local got
  got=$(bash "$b" --decide "$2" "$3" "$4" "$5")
  if [[ $got != "$1" ]]; then echo "WRONG bench rule for $2 $3 $4 $5: $got, wanted $1"; bad=1; fi
}
case_ keep 0.92 1.05 1.70 1.80   # a run of 11.5 minutes: quartiles 10% apart, far below the limit
case_ again 1.10 1.20 1.70 1.80  # the limit lies inside
case_ again 1.15 1.20 1.70 1.80  # on the lower quartile
case_ again 1.00 1.15 1.70 1.80  # on the upper quartile
case_ keep 1.16 1.30 1.70 1.80   # both above: red, and measuring again would only hide it
case_ again 0.95 1.00 2.00 2.20  # the text's limit lies inside
case_ keep 0.95 1.00 2.20 2.40
[[ $bad == 0 ]] && echo "bench rule: 7 cases decided as ruled"
exit $bad
