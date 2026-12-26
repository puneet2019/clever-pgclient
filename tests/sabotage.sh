#!/usr/bin/env bash
# The tools of the suites broken on purpose: every suite that needs a cut must turn red when the cutter never cuts, and every suite that needs a cache hit must turn red when the cache
# is off. tests/sabotage.sh never|nocache SUITE..: runs each suite and says whether it turned red. A suite that stays green is a hole.
# never: tests/kill/cut.pl only forwards (CUT_NEVER=1). nocache: statementCache(n) ignores n in src/options.clvr: this edits the file in place, so run it on a copy of the package.
set -uo pipefail
cd "$(dirname "$0")/.."
mode=$1
shift
if [[ $mode == nocache ]]; then
  sed -i 's/fun PgOptions.statementCache(this, n: U64): PgOptions = this.copy(cacheN = n)/fun PgOptions.statementCache(this, n: U64): PgOptions = this.copy(cacheN = 0u64)/' src/options.clvr
  grep -q 'cacheN = 0u64' src/options.clvr || { echo "SABOTAGE NOT APPLIED"; exit 2; }
else
  export CUT_NEVER=1
fi
for s in "$@"; do
  if bash tests/run.sh --suite "$s" > "out/sabotage.$mode.$s.log" 2>&1; then
    echo "sabotage $mode: $s STAYS GREEN: a hole"
  else
    echo "sabotage $mode: $s turns red: $(grep -a 'WRONG\|FAIL' "out/sabotage.$mode.$s.log" | head -1 | cut -c1-140)"
  fi
done
