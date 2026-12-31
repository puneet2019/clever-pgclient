#!/usr/bin/env bash
# The suites that cut, kill and walk, with the old window. The window of a series is QUEUE - 8 statements (1,016); a series of 60, 100 or 166 statements, which crossed a window of 56 before, is now one piece, and what a
# suite meant to check at the end of a window (a cut in the second piece, a piece that waits behind a failure, the Flush that follows a piece) is not there any more. This script copies the package, sets QUEUE to 64 (a window
# of 56: the line must match, or it stops), gives back to the tests whose sizes were raised their old sizes (every replacement must match, too), and runs the suites of the GROUP in the copy, one after the other (the
# ports of a suite are its own, so a group runs in the lane of the suites it repeats):
#   kill    serieskill (kind 7, the batch of 60, and its count of pieces; all kinds with --full), seriestx (the case of a batch that is led out after its first pieces)
#   model   seriesmodel (series of up to 90 statements), seriesrq (a first answer of 12 MB while 59 requests of 30 KB go out), seriesrest (a rest that waits behind a piece), notices (series of 1,100 statements with a notice each), cancelser (the time limit strikes a series)
#   kept    serieskept (the cases over the window, and the cuts behind every message of the short series)
#   k2      seriesk2 (1 to 166 statements)
#   parts   the unit checks of tests/parts (not in a lane: the plants of SMALL_PLANT are shown red here)
#   wk      serieswk (random walks, all modes), seriesdc (a failure with a window of statements behind it)
# SMALL_PLANT=noflush|rest|halfring plants a defect in the copy (the Flush after a piece is not sent; a piece is built while a rest waits; the ring of the facts of the statements that are out has half the size of
# the window): the group must then be red.
# tests/seriessmall.sh GROUP [full]
set -uo pipefail
export CLEVER_ENGINE=${CLEVER_ENGINE:-lean}
group=$1
full=${2:-}
here=$(pwd)
D=$(mktemp -d)
trap 'rc=$?; if [[ $rc == 0 ]]; then rm -rf "$D"; else echo "   (red: the logs stay in $D)"; fi' EXIT
mkdir -p "$D/pkg"
tar -C "$here" --exclude=./out -cf - . | tar -C "$D/pkg" -xf -
if [[ -e /deps ]]; then ln -s /deps "$D/deps"; else ln -s "$(readlink -f "$here/../deps")" "$D/deps"; fi
cd "$D/pkg"
# replace FILE OLD NEW: the text must be there once
replace() {
  perl -e '($f, $a, $b) = @ARGV; open(F, "<", $f) or exit 1; local $/; $s = <F>; close F; $n = () = $s =~ /\Q$a\E/g; exit 1 unless $n == 1; $s =~ s/\Q$a\E/$b/; open(F, ">", $f) or exit 1; print F $s; close F' "$1" "$2" "$3" \
    || { echo "   WRONG: seriessmall: the replacement did not match in $1: $2"; exit 1; }
}
replace src/series.clvr 'internal const QUEUE: U64 = 1024u64' 'internal const QUEUE: U64 = 64u64'
# the sizes that were raised for the large window
replace tests/seriesdc/main.clvr '{ 1015u64 } else { 1100u64 }' '{ 55u64 } else { 100u64 }'
replace tests/serieskept/directed.clvr '} else if (c == 25u64) { 1102u64 } else if (c == 26u64) { 1101u64 } else if (c == 27u64) { 1102u64 }' '} else if (c == 25u64) { 102u64 } else if (c == 26u64) { 101u64 } else if (c == 27u64) { 102u64 }'
replace tests/seriestx/main.clvr 'listOf(3000u64, false, 100000i64)' 'listOf(1000u64, false, 100000i64)'
replace tests/seriestx/main.clvr '100000i64, 103000i64) == 0i64' '100000i64, 101000i64) == 0i64'
replace tests/seriesrq.sh '$b 4000 2000 $(' '$b 30000 60 $('
replace tests/seriesrq.sh '${n:-0} -lt 2000000 ]]' '${n:-0} -lt 1000000 ]]'
replace tests/seriesrq.sh '$n -lt 6000000 ]]' '$n -lt 2000000 ]]'
case ${SMALL_PLANT:-} in
  noflush) replace src/series.clvr 'if (this.ser.kind == 1u64 && !withSync) {' 'if (false) {' ;;
  rest) replace src/series.clvr '      if (this.ser.restN > 0u64) { return true }
    }
    if (this.ser.synced)' '      if (false) { return true }
    }
    if (this.ser.synced)' ;;
  halfring) replace src/series.clvr 'val ring = if (total < WINDOW) { if (total == 0u64) { 1u64 } else { total } } else { WINDOW }' 'val ring = if (total < WINDOW / 2u64) { if (total == 0u64) { 1u64 } else { total } } else { WINDOW / 2u64 }' ;;
  "") ;;
  *) echo "   WRONG: seriessmall: SMALL_PLANT is noflush, rest or halfring"; exit 1 ;;
esac
clever lock --accept > /dev/null 2>&1
(cd tests/unit && clever lock --accept > /dev/null 2>&1)
export SK_WINDOW=56
bad=0
run() { # SUITE: the suite of tests/run.sh in the copy (SMALL_ONLY=NAME: that one only, to see one suite red)
  [[ -z ${SMALL_ONLY:-} || $SMALL_ONLY == "$1" ]] || return 0
  local log="$D/$1.log" rc=0
  bash tests/run.sh --suite "$1" > "$log" 2>&1 || rc=$?
  grep -a "^   series\|^   WRONG\|^FAIL\|^[A-Za-z]" "$log" | grep -av "^==\|^built" | head -${SMALL_LINES:-14} | sed "s/^   /   seriessmall $group: /"
  if [[ $rc != 0 ]]; then
    echo "   seriessmall $group: $1 is RED (rc $rc)"
    # every line of the nested suite that says WRONG or FAIL (the filter above shows the first lines only), and its logs are kept in the package's out/red as those of any red suite
    grep -aE 'WRONG|FAIL' "$log" | sed "s/^   /   seriessmall $group: /"
    keep="$here/out/red/small-$group-$1.$$"
    mkdir -p "$keep" 2> /dev/null && cp "$log" "$keep/" 2> /dev/null && { cp -r out/red/. "$keep/" 2> /dev/null || true; cp -r out/test/*.log "$keep/" 2> /dev/null || true; echo "   seriessmall $group: the logs of $1 are kept in $keep"; }
    bad=1
  fi
}
case $group in
  kill)
    [[ $full == full ]] || export SK_ONLY=7 SK_SKIP_SMALL=1 TX_MODES=rulings
    run serieskill
    run seriestx ;;
  model)
    run seriesmodel
    run seriesrq
    run seriesrest
    run notices
    run cancelser ;;
  kept) run serieskept ;;
  k2) run seriesk2 ;;
  parts) run parts ;;
  wk)
    if [[ $full == full ]]; then export WK_ROUNDS=300 WK_SEEDS="1 5"; else export WK_ROUNDS=40; fi
    run serieswk
    run seriesdc ;;
  *) echo "   WRONG: seriessmall: the group is kill, model, kept, k2, parts or wk"; exit 1 ;;
esac
if [[ $bad == 0 ]]; then
  echo "   seriessmall $group: window of 56 statements: all green"
else
  echo "   seriessmall $group: window of 56 statements: RED"
  exit 1
fi
