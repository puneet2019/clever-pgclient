#!/usr/bin/env bash
# The random model of the time limits that keep the connection, the handle of another task, notices and LISTEN (tests/cancelmodel): tests/cancelmodel.sh BINARY, inside tests/pg.sh. One program per seed, side by side (each with a connection of its own, the table `cm` shared: every
# id is the seed's): the default set is twelve seeds of 120 rounds, six with the statement cache off and six with it on (16); CANCELMODEL_FULL=1 runs 48 seeds of 150 rounds, eight at a time.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bin=$1
out=$(dirname "$bin")
bad=0
psql -X -q -h 127.0.0.1 -p "$PGPORT" -U postgres -c "CREATE TABLE cm (id int8)" > /dev/null
if [[ ${CANCELMODEL_FULL:-0} == 1 ]]; then seeds=$(seq 1 48); rounds=150; wave=8; else seeds=$(seq 1 12); rounds=120; wave=12; fi
perl "$(dirname "$0")/cancel/slowcancel.pl" ${CANCELMODEL_VIA:-6795} "$PGPORT" 300 > /dev/null 2>&1 < /dev/null &
proxy=$!
"$(dirname "$0")/waitport.sh" ${CANCELMODEL_VIA:-6795} "$proxy" || bad=1
# the logs of an earlier run (a --full run has more of them) would be counted with the ones of this run
rm -f "$out"/cancelmodel.[0-9]*.log
pids=()
n=0
for seed in $seeds; do
  c=0
  [[ $((seed % 2)) == 0 ]] && c=16
  via=0
  [[ $((seed % 3)) == 0 ]] && via=${CANCELMODEL_VIA:-6795}
  CPG_VIA=$via CPG_CACHE=$c tmo 280 "$bin" $rounds $seed > "$out/cancelmodel.$seed.log" 2>&1 < /dev/null &
  pids+=($!)
  n=$((n + 1))
  if [[ $((n % wave)) == 0 ]]; then
    for p in "${pids[@]}"; do wait $p || bad=1; done
    pids=()
  fi
done
for p in "${pids[@]}"; do wait $p || bad=1; done
cat "$out"/cancelmodel.*.log | grep -a 'WRONG' | head -20 | sed 's/^/   /'
lines=$(cat "$out"/cancelmodel.*.log | grep -ac '^cancelmodel seed [0-9]* cache [0-9]*: .*, wrong 0: ok$')
want=$(echo $seeds | wc -w | tr -d ' ')
echo "   cancelmodel: $lines of $want seeds ok ($rounds rounds each)"
# the counts of all seeds together: every one of the eighteen operations ran, and calls were struck by the limit, cancelled by the handle and finished after the cancel: a model in which one of them never happened tests less than it says
sums=$(cat "$out"/cancelmodel.*.log | grep -a '^cancelmodel counts:' | sed 's/^cancelmodel counts://; s/; struck /;/; s/; by the handle /;/; s/; finished after the cancel /;/' | awk -F';' '{ n = split($1, a, " "); for (i = 1; i <= n; i++) o[i] += a[i]; st += $2; h += $3; f += $4 } END { for (i = 1; i <= 18; i++) printf "%d ", o[i]; printf ";%d;%d;%d", st, h, f }')
echo "   cancelmodel counts of all seeds: operations ${sums%%;*}; struck $(echo "$sums" | cut -d';' -f2), by the handle $(echo "$sums" | cut -d';' -f3), finished after the cancel $(echo "$sums" | cut -d';' -f4)"
for v in $(echo "${sums%%;*}") $(echo "$sums" | cut -d';' -f2-4 | tr ';' ' '); do [[ $v -gt 0 ]] || { echo "   WRONG: cancelmodel: an operation or an outcome never happened in any seed (a count of 0): $sums"; bad=1; break; }; done
cat "$out"/cancelmodel.1.log | grep -a '^cancelmodel seed' | head -1 | sed 's/^/   /'
[[ $lines == $want ]] || { echo "   WRONG: cancelmodel: $want lines of ok are due"; bad=1; }
kill $proxy 2> /dev/null || true
exit $bad
