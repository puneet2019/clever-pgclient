#!/usr/bin/env bash
# The cost of a failure in a pipeline: 20,000 statements that all fail against 20,000 that all work, the CPU of the client (user and system, the median of 3 runs each) and the ratio of the two. A failure used to
# walk every statement that was out to work out its mayHaveRun, which with a window of 1,016 statements made it about forty times as dear as an answer; the ratio is held to a bound that has no time in it. The exit code of the program and its two summary lines are judged too.
# tests/seriesfail.sh BINARY, inside tests/pg.sh. FAIL_RATIO_MAX is the bound (default 4).
set -uo pipefail
bin=$1
out=$(dirname "$bin")
bad=0
# run MODE N: one run, its CPU (user + system seconds) is appended to $out/seriesfail.MODE.cpu; its exit code and its output are judged here, not in a subshell
run() {
  local TIMEFORMAT='%U %S' rc
  { time "$bin" "$1" > "$out/seriesfail.$1.out" 2>&1; rc=$?; } 2> "$out/seriesfail.time"
  awk '{ printf "%.3f\n", $1 + $2 }' "$out/seriesfail.time" >> "$out/seriesfail.$1.cpu"
  if [[ $rc != 0 ]]; then echo "   WRONG: seriesfail: the program (mode $1) exited with $rc"; bad=1; fi
}
rm -f "$out/seriesfail.ok.cpu" "$out/seriesfail.fail.cpu"
for i in 1 2 3; do run ok; run fail; done
# every result of the 20,000 is there, and the failed ones are all of them or none
grep -aq '^fail: 20000 results, 0 failed$' "$out/seriesfail.ok.out" || { echo "   WRONG: seriesfail: the working pipeline did not give 20000 results, 0 failed: $(tail -1 "$out/seriesfail.ok.out")"; bad=1; }
grep -aq '^fail: 20000 results, 20000 failed$' "$out/seriesfail.fail.out" || { echo "   WRONG: seriesfail: the failing pipeline did not give 20000 results, 20000 failed: $(tail -1 "$out/seriesfail.fail.out")"; bad=1; }
a=$(sort -g "$out/seriesfail.ok.cpu" | sed -n 2p)
f=$(sort -g "$out/seriesfail.fail.cpu" | sed -n 2p)
grep -ah "^fail" "$out/seriesfail.ok.out" "$out/seriesfail.fail.out" | sed 's/^/   seriesfail: /'
ratio=$(awk -v a="$a" -v f="$f" 'BEGIN { printf "%.2f", f / (a > 0.001 ? a : 0.001) }')
echo "   seriesfail: client CPU of 20,000 statements: all work $a s, all fail $f s: the failures cost $ratio times (at most ${FAIL_RATIO_MAX:-4})"
awk -v r="$ratio" -v m="${FAIL_RATIO_MAX:-4}" 'BEGIN { exit !(r <= m) }' || { echo "   WRONG: seriesfail: a failed statement costs $ratio times an answer"; bad=1; }
[[ $bad == 0 ]] || exit 1
