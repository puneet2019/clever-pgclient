#!/usr/bin/env bash
# mayHaveRun of batch, pipeline and script against the table (tests/serieskill): the proxy tests/kill/cut.pl cuts the connection after
# every byte to the server (c2s) and to the client (s2c), or kills the server's session at 0.2 ms steps (kill); the series of eight kinds include a COMMIT in
# the middle, a CALL that commits, failures and a batch of 60 statements (kind 7: with a window of 56 statements, as in tests/seriessmall.sh, two pieces: cut in the first 300 and 240 bytes and again further on, in the second piece and its answers; with the
# window of 1,016 it is one piece, and the "later pieces" runs cut inside its first). The proxy counts the Flush messages of an uncut run of kind 7, so that the number of pieces is checked, not assumed:
# SK_WINDOW is the window of the build (1016 here, 56 in tests/seriessmall.sh). SK_ONLY=7 runs the first loop for kind 7 only, SK_SKIP_SMALL=1 leaves out the runs through the small socket. tests/serieskill.sh BINARY, inside tests/pg.sh.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bin=$1
out=$(dirname "$bin")
psql -X -q -h 127.0.0.1 -p "$PGPORT" -U postgres << 'S'
CREATE TABLE r (id int8);
CREATE PROCEDURE pcommit(i int8) LANGUAGE plpgsql AS 'BEGIN INSERT INTO r VALUES (i); COMMIT; END';
S
cut=${CUT_PORT:-6120}
export CPG_CUTPORT=$cut
rm -f "$out/serieskill.pieces"
CUT_PIECES="$out/serieskill.pieces" perl "$(dirname "$0")/kill/cut.pl" "$cut" "$PGPORT" &
cutter=$!
"$(dirname "$0")/waitport.sh" "$cut" $cutter || exit 1
bad=0
# the table is emptied before every run of the program: its ids are the same in every run that starts at the same byte
clean() { [[ -z ${SK_NOCLEAN:-} ]] || return 0; psql -X -q -h 127.0.0.1 -p "$PGPORT" -U postgres -c 'TRUNCATE r' > /dev/null; }
gone() { "$(dirname "$0")/gone.sh" "$@" || { echo "   WRONG: a process of this suite is still there after it was stopped: $*"; bad=1; }; }
for mode in c2s s2c kill; do
  case $mode in kill) f=0 t=12 ;; c2s) f=0 t=300 ;; *) f=0 t=240 ;; esac
  [[ -n ${SK_FROM:-} ]] && { f=$SK_FROM; t=$SK_TO; }
  clean
  tmo 550 "$bin" "$mode" "$f" "$t" 7 ${SK_ONLY:-99} > "$out/serieskill.$mode.log" 2>&1 || { bad=1; echo "   serieskill $mode: FAILED"; head -25 "$out/serieskill.$mode.log"; continue; }
  echo "   serieskill $mode: $(tail -1 "$out/serieskill.$mode.log")"
done
# the number of pieces of the batch of 60 (kind 7), counted by the proxy on a run that is not cut (k beyond its end): one Flush when the window is under 60, none when it is not
clean
SK_UNCUT=1 tmo 120 "$bin" c2s 99999 100000 1 7 > "$out/serieskill.pieces.log" 2>&1 || { bad=1; echo "   serieskill pieces: FAILED"; head -25 "$out/serieskill.pieces.log"; }
fl=$(grep -a '^app c99999 ' "$out/serieskill.pieces" | tail -1 | awk '{print $4}')
want=0
[[ 60 -gt ${SK_WINDOW:-1016} ]] && want=1
echo "   serieskill pieces: the batch of 60 had ${fl:-0} Flush messages, wanted $want (window ${SK_WINDOW:-1016})"
[[ ${fl:-0} == "$want" ]] || { echo "   WRONG: serieskill pieces: the batch of 60 had ${fl:-0} Flush messages, wanted $want: kind 7 does not cut where it is meant to"; gone "$cutter"; exit 1; }
# the batch of 60 (kind 7) is cut in the second piece when the window is under 60 and otherwise in its first, and in the answers to it too, every 7th byte
for mode in c2s s2c; do
  case $mode in c2s) f=300 t=9000 ;; *) f=240 t=6000 ;; esac
  clean
  tmo 550 "$bin" "$mode" "$f" "$t" 7 7 > "$out/serieskill.$mode.late.log" 2>&1 || { bad=1; echo "   serieskill $mode (later pieces): FAILED"; head -25 "$out/serieskill.$mode.late.log"; continue; }
  echo "   serieskill $mode (later pieces, from $f to $t): $(tail -1 "$out/serieskill.$mode.late.log")"
done
gone "$cutter"
# the same cuts and the cuts inside a rest: through a socket that looks like a real network (segment size 536, buffers of 4096: a piece waits in `out` in part); kinds 8 and 9 are forty statements of 3 KB, kind 10 a statement and one of 20 MB behind it
[[ -z ${SK_SKIP_SMALL:-} ]] || exit $bad
CUT_SMALL=1 perl "$(dirname "$0")/kill/cut.pl" 6122 "$PGPORT" &
cutter=$!
"$(dirname "$0")/waitport.sh" 6122 $cutter || exit 1
export CPG_CUTPORT=6122
for spec in "c2s 0 300 7 99" "s2c 0 240 7 99" "c2s 300 125000 997 8" "c2s 300 125000 997 9" "c2s 100 60000 997 10"; do
  set -- $spec
  clean
  tmo 550 "$bin" "$1" "$2" "$3" "$4" "$5" > "$out/serieskill.small.$1.$5.log" 2>&1 || { bad=1; echo "   serieskill small $1 ($5): FAILED"; head -25 "$out/serieskill.small.$1.$5.log"; continue; }
  echo "   serieskill small $1 (kinds $5, from $2 to $3): $(tail -1 "$out/serieskill.small.$1.$5.log")"
done
gone "$cutter"
exit $bad
