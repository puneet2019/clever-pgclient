#!/usr/bin/env bash
# Every field of a connection is in tools/rest.list with what becomes of it in a pool: tests/restlist.sh [names]. No server, no compiler.
#   Red when a type of the connection has a field that the list does not name (somebody added one and did not decide), when the list names one that is gone, or has a word that is not one of
#     rests    it is in src/rest.clvr (or in the two functions of row.clvr that it calls), as a word, as a moved value or packed
#     new      it wakes with the value of a new connection
#     forbids  a value other than the one of a new connection keeps the connection from resting: it is closed
#     shared   an atomic that the copies and the handles of the last user keep; the next one has a new one
#   and when a field that `rests` is not named in src/rest.clvr. Then the controls: a field that is added, a line that is missing. `names` prints the fields.
set -uo pipefail
cd "$(dirname "$0")/.."

fields() { # DIR: Type.field, one a line
  perl -0ne '
    s{//[^\n]*}{}g;
    for my $t (qw(Pg Core Row Cache Cancel Ser Notes Nots)) {
      while (/^(?:internal\s+)?data\s+$t\((.*?)\)(?=\s*(?:\n|$))/msg) {
        my $b = $1;
        print "$t.$_\n" for $b =~ /\b(?:val|var)\s+(\w+)\s*:/g;
      }
    }' "$1"/api.clvr "$1"/core.clvr "$1"/row.clvr "$1"/cache.clvr "$1"/cancel.clvr "$1"/series.clvr "$1"/notify.clvr
}
if [[ ${1:-} == names ]]; then fields src; exit 0; fi

check() { # DIR LIST: prints what is wrong
  local f rest
  rest=$(grep -hv '^ *//' "$1/rest.clvr"; sed -nE '/fun (rowTakeLearnt|rowPutLearnt|rowLearn|rowTakeBuf)\(/,/^}/p' "$1/row.clvr"; grep "fun rowLearnt(" "$1/row.clvr")
  diff <(fields "$1" | sort) <(grep -v '^#' "$2" | awk 'NF { print $1 }' | sort) | sed -nE 's/^< (.*)/\1 is a field and tools\/rest.list does not say what becomes of it/p; s/^> (.*)/\1 is in tools\/rest.list and is no field/p'
  grep -v '^#' "$2" | awk 'NF && $2 !~ /^(rests|new|forbids|shared)$/ { print $1 " has no known word: " $2 }'
  grep -v '^#' "$2" | awk 'NF && NF < 3 { print $1 " has no reason" }'
  while read -r f _; do
    grep -qE "\b(this|c|r)\.([a-z]+\.)?${f#*.}\b" <<< "$rest" || echo "$f rests, and src/rest.clvr does not touch it"
  done < <(grep -v '^#' "$2" | awk '$2 == "rests"')
}

bad=0
wrong=$(check src tools/rest.list)
n=$(fields src | wc -l | tr -d ' ')
if [[ -n $wrong || $n -lt 150 ]]; then echo "$wrong"; echo "   WRONG: restlist: $n fields"; bad=1
else echo "   restlist: $n fields, $(grep -v '^#' tools/rest.list | awk '{ n[$2]++ } END { printf "%d rest, %d are new, %d forbid resting, %d shared", n["rests"], n["new"], n["forbids"], n["shared"] }')"; fi

D=$(mktemp -d)
trap 'rm -rf "$D"' EXIT
for t in Core:core Row:row Cache:cache Cancel:cancel Ser:series Notes:notify Nots:notify Pg:api; do
  rm -rf "$D/src"
  cp -r src "$D/src"
  perl -0pi -e "s/^((?:internal )?data ${t%:*}\\()/\$1val zz: U64, /m" "$D/src/${t#*:}.clvr"
  wrong=$(check "$D/src" tools/rest.list)
  grep -q "^${t%:*}.zz is a field" <<< "$wrong" || { echo "   WRONG: restlist control: a field added to ${t%:*} is not seen"; bad=1; }
done
# Who says that a connection lies in its slot or is closed (Rests), and that a bell was rung (Rung): the book believes it, so only the functions that do it may.
witness() { # DIR: the function around each place that makes one
  perl -ne 'chomp; $f = $1 if /^(?:(?:private|internal|suspend|public)\s+)*fun\s+([\w.]+)/; s{//.*}{}; next if /\bdata\s+(?:Rests|Rung)\(/; print "$f $1\n" while /\b(Rests|Rung)\(/g' "$1"/*.clvr | sort | tr '\n' ','
}
due='bellRing Rung,poolClosed Rests,poolCut Rests,slotLay Rests,'
w=$(witness src)
[[ $w == "$due" ]] || { echo "   WRONG: restlist: Rests or Rung is made in: $w"; bad=1; }
for t in 's/(internal fun poolLay\()/internal fun zz1(): Rests = Rests(true)\n$1/' 's/(internal fun poolRing\()/internal fun zz2(): Rung = Rung(1u64)\n$1/'; do
  rm -rf "$D/src"
  cp -r src "$D/src"
  perl -0pi -e "$t" "$D/src/pool.clvr"
  [[ $(witness "$D/src") != "$due" ]] && ! cmp -s src/pool.clvr "$D/src/pool.clvr" || { echo "   WRONG: restlist control: a second place that makes a witness is not seen"; bad=1; }
done
grep -v '^Core.leasePool ' tools/rest.list > "$D/list"
wrong=$(check src "$D/list")
grep -q '^Core.leasePool is a field' <<< "$wrong" || { echo "   WRONG: restlist control: a missing line is not seen"; bad=1; }
[[ $bad == 0 ]] && echo "   restlist: 11 controls red"
exit $bad
