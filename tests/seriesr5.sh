#!/usr/bin/env bash
# programs, tests/seriesr5.sh NAME BINARY, inside tests/pg.sh.
#   mc  minimal cases from the random test: PREPARE TRANSACTION without a BEGIN, a COMMIT that fails inside a block, a script that fails in transaction() with 40001; every way out, close() too
#   nu  the reading loop over a pipeline [a statement that fails with 40001, INSERT], outside a transaction, without err() between the results
#   kp  fixed cases of what was kept, and the server's bytes cut after 1 to 420
#   pb  the BEGIN of begin() or transaction() cancelled in the server; pb.pl is the proxy that sends the cancel
# Each prints HIDDEN for a row behind "failure, mayHaveRun false"; none may be there. mc and kp also: false with an empty err() means nothing was kept.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
name=$1; bin=$2
dir=$(dirname "$0")
out=$(dirname "$bin")
bad=0
gone() { "$dir/gone.sh" "$@" || { echo "   WRONG: a process of this suite is still there after it was stopped: $*"; bad=1; }; }
case $name in
  mc)
    tmo 300 "$bin" > "$out/seriesmc.log" 2>&1 < /dev/null || bad=1
    n=$(grep -ac '^HIDDEN' "$out/seriesmc.log"); e=$(grep -a ': false, no error: ' "$out/seriesmc.log" | grep -ac 'kept [1-9]')
    echo "   seriesmc: $(grep -ac '^ok\|^needless\|^HIDDEN' "$out/seriesmc.log") lines, HIDDEN $n, false with an empty err() and a row kept $e, needless $(grep -ac '^needless' "$out/seriesmc.log")"
    grep -a '^HIDDEN' "$out/seriesmc.log" | head -8 | cut -c1-260 | sed 's/^/   /'
    [[ $n == 0 && $e == 0 ]] || bad=1 ;;
  nu)
    # the program exits 1 for every HIDDEN line, the exceptions below included: its exit code is not used, the lines are
    tmo 300 "$bin" > "$out/seriesnu.log" 2>&1 < /dev/null
    [[ -s "$out/seriesnu.log" ]] || bad=1
    # Not counted as defects (a failure speaks for its statement while the series goes on): the loop that stopped at the failure with the series still open and err() asked at once (the INSERT behind it is
    # in the server already, but the series is not over), and a call (exec()) that meets the failure while the series is still open and is refused: the series is not over, err() has the failure of the statement, and the next finish() or rollback() speaks for the whole. Everything else must be 0.
    n=$(grep -a '^HIDDEN' "$out/seriesnu.log" | grep -avc 'the loop alone, then err()\|then exec()')
    echo "   seriesnu: $(tail -1 "$out/seriesnu.log"); HIDDEN after the exceptions: $n"
    grep -a '^HIDDEN' "$out/seriesnu.log" | head -8 | cut -c1-260 | sed 's/^/   /'
    [[ $n == 0 ]] || bad=1 ;;
  kp)
    perl "$dir/kill/cut.pl" 6197 "$PGPORT" > /dev/null 2>&1 &
    c=$!
    "$dir/waitport.sh" 6197 $c || exit 1
    tmo 500 "$bin" 6197 > "$out/serieskp.log" 2>&1 < /dev/null || bad=1
    grep -a '^part' "$out/serieskp.log" | cut -c1-200 | sed 's/^/   serieskp: /'
    gone "$c" ;;
  pb)
    perl "$dir/seriespb/pb.pl" 6198 "$PGPORT" > /dev/null 2>&1 &
    c=$!
    "$dir/waitport.sh" 6198 $c || exit 1
    for w in 0 1 2 3 4 5; do
      tmo 200 "$bin" 6198 ${SPB_ROUNDS:-500} $w > "$out/seriespb.$w.log" 2>&1 < /dev/null || bad=1
      echo "   seriespb: $(tail -1 "$out/seriespb.$w.log" | cut -c1-200)"
      grep -a '^HIDDEN' "$out/seriespb.$w.log" | head -2 | cut -c1-200 | sed 's/^/   /'
    done
    # the cancel must have hit the BEGIN: the server's log says so (non-vacuous)
    hits=$(grep -a -A1 'canceling statement due to user request' "$PGLOG" 2> /dev/null | grep -ac 'STATEMENT:  BEGIN')
    echo "   seriespb: cancels that hit a BEGIN: $hits"
    [[ $hits -ge 5 ]] || { echo "   WRONG: seriespb: no cancel hit a BEGIN (VACUOUS)"; bad=1; }
    gone "$c" ;;
esac
[[ $bad == 0 ]] || exit 1
