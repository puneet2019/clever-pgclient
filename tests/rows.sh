#!/usr/bin/env bash
# The rows of the scripted server tests/rows/srv2.pl against the values its seeds say (tests/rows,
# program): tests/rows.sh BINARY. Results cut into random pieces with
# notices between the rows (several calls of pgwire_rows in one batch), one() between
# notices, one row of 2049 to 65535 columns, and the time limit with rows slow, notices
# without end and rows without end. Exits 1 if any run is wrong or does not end in 100 s.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bin=$1
dir=$(dirname "$0")
port=5900
perl "$dir/rows/srv2.pl" $port &
srv=$!
"$dir/waitport.sh" $port $srv || exit 1
log=$(dirname "$bin")
bad=0
gone() { "$(dirname "$0")/gone.sh" "$@" || { echo "   WRONG: a process of this suite is still there after it was stopped: $*"; bad=1; }; }
run() { # NAME ARGS..
  local name=$1
  shift
  tmo 100 "$bin" $port "$@" > "$log/rows.$name.log" 2>&1
  local s=$?
  echo "   rows $name: $(tail -1 "$log/rows.$name.log") [exit $s]"
  [[ $s == 0 ]] || { grep -E 'WRONG|good false' "$log/rows.$name.log"; return 1; }
}
run a rows 1 150 &
pa=$!
run b rows 150 300 &
pb=$!
run c rows 300 420 &
pc=$!
run one one 1 900 || bad=1
for p in $pa $pb $pc; do wait $p || bad=1; done
for w in 2049 4096 20000 65535; do run wide$w wide $w 0 || bad=1; done
run time time 0 0 || bad=1
gone $srv
exit $bad
