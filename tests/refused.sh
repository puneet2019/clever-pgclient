#!/usr/bin/env bash
# The programs of tests/refused must not compile, and each for the reason that tests/refused/WHY
# gives (a line each: the directory, then a piece of the compiler's message): tests/refused.sh
# prints `refused NAME: <first line>` for each, and exits 1 if one is accepted or refused for
# another reason.
set -uo pipefail
export CLEVER_ENGINE=${CLEVER_ENGINE:-lean}
cd "$(dirname "$0")/refused"
bad=0
while read -r name why; do
  log=$(cd "$name" && clever check main.clvr 2>&1)
  if grep -q '^ok' <<< "$log"; then echo "FAIL     $name was accepted"; bad=1
  elif grep -qF -- "$why" <<< "$log"; then echo "refused  $name: $(head -1 <<< "$log" | cut -c1-120)"
  else echo "FAIL     $name: another reason: $(head -2 <<< "$log")"; bad=1; fi
done < WHY
exit $bad
