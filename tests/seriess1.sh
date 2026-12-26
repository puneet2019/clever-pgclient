#!/usr/bin/env bash
# a handle that started something (a query, a batch, a pipeline) and whose copy (share()) took over says mayHaveRun TRUE about
# what it sent itself, in the failure of its next call and of close() (false needs positive evidence); a handle with nothing open says false (the last case). tests/seriess1.sh BINARY, inside tests/pg.sh.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bin=$1
out=$(dirname "$bin")
bad=0
tmo 60 "$bin" > "$out/seriess1.log" 2>&1 < /dev/null || bad=1
grep -a '^kind' "$out/seriess1.log" | cut -c1-400 | sed 's/^/   seriess1: /'
[[ $(grep -ac '^kind [012] ' "$out/seriess1.log") == 3 ]] || bad=1
for k in 0 1 2; do grep -a "^kind $k " "$out/seriess1.log" | grep -aq 'first handle false \[[^]]*ran true\]' || { echo "   WRONG: kind $k: the first handle does not say ran true"; bad=1; }; done
for k in 1 2; do grep -a "^kind $k " "$out/seriess1.log" | grep -aq 'close false \[[^]]*ran true\]' || { echo "   WRONG: kind $k: close() does not say ran true"; bad=1; }; done
! grep -aq '^kind 4 .* HIDDEN' "$out/seriess1.log" || { echo "   WRONG: a handle in doubt says ran false with rows kept (kind 4)"; bad=1; }
[[ $(grep -ac '^kind 4 ' "$out/seriess1.log") == 4 ]] || bad=1
! grep -aq '^kind 5 .* HIDDEN' "$out/seriess1.log" || { echo "   WRONG: a series that is over, with its outcome unsaid, says ran false with rows kept (kind 5)"; bad=1; }
[[ $(grep -ac '^kind 5 ' "$out/seriess1.log") == 1 ]] || bad=1
grep -a '^kind 3' "$out/seriess1.log" | grep -aq 'ran false\].*close .*ran false\]' || { echo "   WRONG: kind 3 (nothing open) does not say ran false"; bad=1; }
[[ $bad == 0 ]] || exit 1
