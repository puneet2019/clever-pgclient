#!/usr/bin/env bash
# How many sends does a series take? A batch and a pipeline of 128 and of 1,000 statements go through tests/seriespieces/px.pl (5 ms in each direction), which counts the Flush messages (a batch
# sends one after each piece but its last, which ends in the Sync), the Syncs, and the turns of the client (round trips). The bounds are not times: a batch of 1,000 statements is a few pieces and a pipeline
# of 1,000 a few turns, however fast or slow the machine is. With a window of 56 statements and a piece sent for every answer, the same programs took about 70 and 900 pieces.
# tests/seriespieces.sh BINARY, inside tests/pg.sh.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bin=$1
dir=$(dirname "$0")
out=$(dirname "$bin")
log="$out/seriespieces.proxy"
: > "$log"
bad=0
px=6199
perl "$dir/seriespieces/px.pl" $px "$PGPORT" "$log" 5 > /dev/null 2>&1 &
c=$!
"$dir/waitport.sh" $px "$c" || exit 1
tmo 120 "$bin" $px > "$out/seriespieces.log" 2>&1 < /dev/null || bad=1
cat "$out/seriespieces.log" | sed 's/^/   seriespieces: /'
kill $c 2> /dev/null
# check NAME KIND LIMIT: the field of the line of the application NAME
field() { grep -a "^app $1 " "$log" | head -1 | awk -v f="$2" '{ for (i = 1; i < NF; i++) if ($i == f) print $(i + 1) }'; }
check() { # NAME FIELD MAX
  local v
  v=$(field "$1" "$2")
  if [[ -z $v ]]; then echo "   WRONG: seriespieces: no line for $1 in the proxy's log"; bad=1; return; fi
  if [[ $v -gt $3 ]]; then echo "   WRONG: seriespieces: $1: $2 $v, more than $3"; bad=1; else echo "   seriespieces: $1: $2 $v (at most $3)"; fi
}
check batch128 flush ${PIECES_B128:-1}
check batch1000 flush ${PIECES_B1000:-4}
check batch1000 sync 1
check pipeline128 turns ${TURNS_P128:-4}
check pipeline1000 turns ${TURNS_P1000:-6}
check batch1000 turns ${TURNS_B1000:-6}
echo "   seriespieces: $(grep -aEc '^app (batch|pipeline)' "$log") connections counted; $([[ $bad == 0 ]] && echo 'all within bounds' || echo 'OUT OF BOUNDS')"
[[ $bad == 0 ]] || exit 1
