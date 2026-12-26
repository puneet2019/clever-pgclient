#!/usr/bin/env bash
# The statement cache (tests/cache), tests/cache.sh BINARY [MODE..], inside tests/pg.sh. The scenarios of the scripted server
# (tests/cache/srv6.pl) are compared line by line with the flights it must have been sent; then the real server: the answers, DDL,
# DEALLOCATE, DISCARD ALL, search_path, rollbacks, keys, limits, prepare (`live`), and 20,000 different statements on a heap of
# 8 MiB (`mem`). Exits 1 if anything is wrong.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bin=$1
dir=$(dirname "$0")/cache
out=$(dirname "$bin")
bad=0
gone() { "$(dirname "$0")/gone.sh" "$@" || { echo "   WRONG: a process of this suite is still there after it was stopped: $*"; bad=1; }; }
# NAME MODE PORT, then the lines of the trace that the server must have printed (each compared whole)
scen() {
  local name=$1 mode=$2 port=$3
  shift 3
  perl "$dir/srv6.pl" "$port" "$mode" > "$out/cache.$name.trace" 2> "$out/cache.$name.err" &
  local srv=$!
  "$(dirname "$0")/waitport.sh" "$port" $srv || exit 1
  tmo 60 "$bin" wire "$name" "$port" > "$out/cache.$name.log" 2>&1
  local s=$?
  gone "$srv"
  wait "$srv" 2> /dev/null
  local good=1 i=0
  [[ $s == 0 ]] || good=0
  [[ $(wc -l < "$out/cache.$name.trace" | tr -d ' ') == "$#" ]] || good=0
  for want in "$@"; do
    i=$((i + 1))
    [[ $(sed -n "${i}p" "$out/cache.$name.trace") == "$want" ]] || good=0
  done
  if [[ $good == 1 ]]; then echo "   cache $name: ok ($# flights)"; else
    echo "   cache $name: WRONG [exit $s, wanted $# flights]"
    echo "   wanted:"; printf '     %s\n' "$@"
    echo "   got:"; sed 's/^/     /' "$out/cache.$name.trace"
    head -5 "$out/cache.$name.log"
    bad=1
  fi
}
U1='P[](SELECT 1) B[>] DS[] E S'
U2='P[](SELECT 2) B[>] DS[] E S'
scen off plain 5801 "$U1" "$U2" "$U1" "$U2"
# A A B B A C C A with room for two: the hit of A (flight 5) makes B the least recently used, and B goes when C enters
ON=("$U1" 'P[c1](SELECT 1) B[>c1] DS[c1] E S' "$U2" 'P[c2](SELECT 2) B[>c2] DS[c2] E S' 'B[>c1] DP[] E S'
  'P[](SELECT 3) B[>] DS[] E S' 'CS[c2] P[c3](SELECT 3) B[>c3] DS[c3] E S' 'B[>c1] DP[] E S')
scen on plain 5802 "${ON[@]}"
scen pool-cap2 pool-cap2 5803 "${ON[@]}"
scen pool-tx0 pool-tx0 5804 "$U1" "$U1" "$U1"
scen pool-sess0 pool-sess0 5837 "$U1" 'P[c1](SELECT 1) B[>c1] DS[c1] E S' 'B[>c1] DP[] E S'
scen pool-session pool-session 5805 "$U1" 'P[c1](SELECT 1) B[>c1] DS[c1] E S' 'B[>c1] DP[] E S'
ST=("$U1" 'P[c1](SELECT 1) B[>c1] DS[c1] E S' 'B[>c1] DP[] E S' 'CS[c1] P[c2](SELECT 1\n-- rP_1) B[>c2] DS[c2] E S' 'B[>c2] DP[] E S')
# 26000 does not change the text (only a 0A000 raises the connection's number)
ST26=("$U1" 'P[c1](SELECT 1) B[>c1] DS[c1] E S' 'B[>c1] DP[] E S' 'CS[c1] P[c2](SELECT 1) B[>c2] DS[c2] E S' 'B[>c2] DP[] E S')
scen stale stale 5806 "${ST[@]}"
scen stale26 stale26 5807 "${ST26[@]}"
scen stale-always stale-always 5808 "$U1" 'P[c1](SELECT 1) B[>c1] DS[c1] E S' 'CS[c1] P[c2](SELECT 1\n-- rP_1) B[>c2] DS[c2] E S' 'CS[c2] P[c3](SELECT 1) B[>c3] DS[c3] E S' 'CS[c3] P[c4](SELECT 1\n-- rP_2) B[>c4] DS[c4] E S'
Q='P[](SELECT $1::int8) B[>] DS[] E S'
scen firstbind firstbind 5816 "$Q" 'P[c1](SELECT $1::int8) B[>c1] DS[c1] E S' 'B[>c1] DS[c1] E S' 'B[>c1] DP[] E S'
scen prep-hit plain 5817 "$U1" 'P[c1](SELECT 1) B[>c1] DS[c1] E S' 'B[>c1] DP[] E S'
scen prep-full plain 5818 'P[c1](SELECT 1) DS[c1] S' 'P[](SELECT 3) B[>] DS[] E S'
scen prep-uncached plain 5819 "$U1" 'P[c1](SELECT 1) B[>c1] DS[c1] E S'
scen prep-begun plain 5820 'P[](BEGIN) B[>] E P[c1](SELECT 1) DS[c1] S'
# the repeat under what is left of the caller's own limit: only the exit code (the trace of a flight that was left is not told)
perl "$dir/srv6.pl" 5821 slowrep > /dev/null 2>&1 &
srvx=$!
"$(dirname "$0")/waitport.sh" 5821 $srvx || exit 1
timeout 30 "$bin" wire timeout-repeat 5821 > "$out/cache.timeout-repeat.log" 2>&1 && echo "   cache timeout-repeat: ok" || { echo "   cache timeout-repeat: WRONG"; head -3 "$out/cache.timeout-repeat.log"; bad=1; }
gone "$srvx"
# an error at Bind of a hit that is not 0A000 or 26000 (here 22012, as 22P02 after a changed parameter type) raises the number: the next named Parse carries it
scen other other 5815 "$U1" 'P[c1](SELECT 1) B[>c1] DS[c1] E S' 'B[>c1] DP[] E S' 'CS[c1] P[c2](SELECT 1\n-- rP_1) B[>c2] DS[c2] E S'
# transaction control is never an entry
TC=()
for q in 'COMMIT' 'BEGIN' ' /* c */ SAVEPOINT a' 'ROLLBACK TO a' 'RELEASE a' 'START TRANSACTION' "PREPARE TRANSACTION 'x'" 'ROLLBACK' '-- c\nEND' 'ABORT'; do
  for _ in 1 2 3; do TC+=("P[]($q) B[>] DS[] E S"); done
done
scen tx25 stale25 5828 "$U1" 'P[c1](SELECT 1) B[>c1] DS[c1] E S' 'P[](BEGIN) B[>] E B[>c1] DP[] E S' 'B[>c1] DP[] E S'
scen closes5 plain 5829 'P[c1](SELECT 1) DS[c1] S' 'P[c2](SELECT 2) DS[c2] S' 'P[c3](SELECT 3) DS[c3] S' 'P[c4](SELECT 4) DS[c4] S' 'P[c5](SELECT 5) DS[c5] S' \
  'CS[c1] CS[c2] CS[c3] P[](SELECT 6) B[>] DS[] E S' 'CS[c4] CS[c5] P[](SELECT 7) B[>] DS[] E S' 'P[](SELECT 8) B[>] DS[] E S'
scen begin-bad parse-bad 5830 'P[](BAD) B[>] DS[] E S' 'P[](BEGIN) B[>] E P[c1](BAD) B[>c1] DS[c1] E S' 'P[c2](BAD) B[>c2] DS[c2] E S'
scen newrepeat newbind 5831 "$U1" 'P[c1](SELECT 1) B[>c1] DS[c1] E S' 'CS[c1] P[c2](SELECT 1\n-- rP_1) B[>c2] DS[c2] E S'
scen uncached-repeat stale 5832 "$U1" 'P[c1](SELECT 1) B[>c1] DS[c1] E S' 'B[>c1] DP[] E S' 'CS[c1] P[c2](SELECT 1\n-- rP_1) B[>c2] DS[c2] E S' "$U1"
scen close-open other 5833 'P[c1](SELECT 1) DS[c1] S' 'B[>c1] DP[] E S' 'B[>c1] DP[] E S' 'CS[c1] P[c2](SELECT 1\n-- rP_1) B[>c2] DS[c2] E S' \
  'P[](SELECT 2) B[>] DS[] E S' 'P[c3](SELECT 2\n-- rP_1) B[>c3] DS[c3] E S' 'P[](SELECT 3) B[>] DS[] E S' 'CS[c2] P[c4](SELECT 3\n-- rP_1) B[>c4] DS[c4] E S'
F='SELECT FULL'
scen full full 5834 "P[]($F) B[>] DS[] E S" "P[c1]($F) B[>c1] DS[c1] E S" "CS[c1] P[c2]($F\n-- rP_1) B[>c2] DS[c2] E S" 'CS[c2] P[](SELECT 1) B[>] DS[] E S' 'P[c3](SELECT 1) B[>c3] DS[c3] E S' \
  "P[c4]($F) B[>c4] DS[c4] E S" "CS[c4] P[c5]($F\n-- rP_2) B[>c5] DS[c5] E S"
scen prep-full0a full 5836 "P[c1]($F) DS[c1] S" "CS[c1] P[c2]($F\n-- rP_1) DS[c2] S" 'CS[c2] P[c3](SELECT 1) DS[c3] S'
scen heal pgb 5835 "$U1" 'P[c1](SELECT 1) B[>c1] DS[c1] E S' 'B[>c1] DP[] E S' 'P[](DDL) B[>] DS[] E S' 'B[>c1] DP[] E S' 'CS[c1] P[c2](SELECT 1\n-- rP_1) B[>c2] DS[c2] E S' 'B[>c2] DP[] E S' \
  "$U2" 'P[c3](SELECT 2\n-- rP_1) B[>c3] DS[c3] E S'
scen series-uncached plain 5838 "$U1" 'P[c1](SELECT 1) B[>c1] DS[c1] E S' 'P[](SELECT 1) B[>] DS[] E P[](SELECT 1) B[>] DS[] E S' 'B[>c1] DP[] E S'
scen extreme extreme 5827 'P[](SELECT 1) B[>] DS[] E S'
scen txctl plain 5822 "${TC[@]}"
# a prepared key that is forgotten keeps its mark (the pin belongs to the key)
scen mark-bad other 5823 'P[c1](SELECT 1) DS[c1] S' 'B[>c1] DP[] E S' 'B[>c1] DP[] E S' 'CS[c1] P[c2](SELECT 1\n-- rP_1) B[>c2] DS[c2] E S' \
  'P[](SELECT 2) B[>] DS[] E S' 'P[c3](SELECT 2\n-- rP_1) B[>c3] DS[c3] E S' 'P[](SELECT 3) B[>] DS[] E S' 'CS[c3] P[c4](SELECT 3\n-- rP_1) B[>c4] DS[c4] E S' 'B[>c2] DP[] E S'
scen mark-tx stale 5824 'P[c1](SELECT 1) DS[c1] S' 'B[>c1] DP[] E S' 'P[](BEGIN) B[>] E B[>c1] DP[] E S' 'CS[c1] P[c2](SELECT 1\n-- rP_1) B[>c2] DS[c2] E S'
scen mark-close other 5825 'P[c1](SELECT 1) DS[c1] S' 'B[>c1] DP[] E S' 'B[>c1] DP[] E S' 'CS[c1] P[](SELECT 1) B[>] DS[] E S'
scen mark-full other 5826 'P[c1](SELECT 1) DS[c1] S' 'P[c2](SELECT 2) DS[c2] S' 'B[>c1] DP[] E S' 'B[>c2] DP[] E S' 'B[>c1] DP[] E S' 'CS[c1] B[>c2] DP[] E S'
scen exec0A000 exec0A000 5809 "$U1" 'P[c1](SELECT 1) B[>c1] DS[c1] E S' 'B[>c1] DP[] E S'
scen tx stale 5810 "$U1" 'P[c1](SELECT 1) B[>c1] DS[c1] E S' 'P[](BEGIN) B[>] E B[>c1] DP[] E S' 'CS[c1] P[c2](SELECT 1\n-- rP_1) B[>c2] DS[c2] E S'
scen parse-bad parse-bad 5811 'P[](BAD) B[>] DS[] E S' 'P[c1](BAD) B[>c1] DS[c1] E S' 'P[c2](BAD) B[>c2] DS[c2] E S' "$U1"
scen uncached plain 5812 "$U1" 'P[c1](SELECT 1) B[>c1] DS[c1] E S' 'B[>c1] DP[] E S' "$U1" 'B[>c1] DP[] E S'
scen prepare plain 5813 'P[c1](SELECT 1) DS[c1] S' 'B[>c1] DP[] E S' 'CS[c1] P[](SELECT 2) B[>] DS[] E S'
scen collision plain 5814 "$U1" 'P[c1](SELECT 2) B[>c1] DS[c1] E S' 'P[c2](SELECT 1) B[>c2] DS[c2] E S' 'B[>c1] DP[] E S' 'B[>c2] DP[] E S' 'B[>c1] DP[] E S'
# the real server
for m in "live" "types" "mem 20000"; do
  # shellcheck disable=SC2086
  tmo 200 "$bin" $m > "$out/cache.${m%% *}.log" 2>&1
  s=$?
  echo "   cache ${m%% *}: $(tail -1 "$out/cache.${m%% *}.log") [exit $s]"
  if [[ $s != 0 ]]; then grep -v '^ok ' "$out/cache.${m%% *}.log" | head -20; bad=1; fi
done
exit $bad
