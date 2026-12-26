#!/usr/bin/env bash
# as a matrix (tests/serieshg): a batch or pipeline in which a statement fails while the rest of a piece waits, 4 positions of the failing statement x 4 sizes (40 KB to 20 MB) x batch and
# pipeline x 7 ways out, over the plain loopback and over a socket that looks like a real network; each case must leave a working connection and none may hang to the limit of 10 s. tests/serieshg.sh BINARY, inside tests/pg.sh.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bad=0
bin=$1
dir=$(dirname "$0")
out=$(dirname "$bin")
gone() { "$dir/gone.sh" "$@" || { echo "   WRONG: a process of this suite is still there after it was stopped: $*"; bad=1; }; }
tmo 280 "$bin" 0 15 > "$out/serieshg.loop.log" 2>&1 < /dev/null || bad=1
grep -a '^serieshg\|^WRONG\|^no login\|^setup' "$out/serieshg.loop.log" | sed 's/^serieshg/serieshg loopback/; s/^/   /' | cut -c1-260
CUT_SMALL=1 perl "$dir/kill/cut.pl" 6195 "$PGPORT" > /dev/null 2>&1 &
cutter=$!
"$dir/waitport.sh" 6195 $cutter || exit 1
tmo 400 "$bin" 6195 ${SLOW_SIZES:-15} > "$out/serieshg.slow.log" 2>&1 < /dev/null || bad=1
grep -a '^serieshg\|^WRONG\|^no login\|^setup' "$out/serieshg.slow.log" | sed 's/^serieshg/serieshg slow/; s/^/   /' | cut -c1-260
gone "$cutter"
[[ $bad == 0 ]] || exit 1
