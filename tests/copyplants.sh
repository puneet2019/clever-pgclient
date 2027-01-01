#!/usr/bin/env bash
# The rules of COPY broken one at a time (tests/copyplants.txt; those of the lists: tests/listplants.txt), in a copy of the package: tests/copyplants.sh OUT. The suite of the plant must turn red by a WRONG line, not by a crash
# or a build that fails. PLANTS: only those whose name fits this pattern; PART="I N": the I-th of N parts. PGPORT is the port of PostgreSQL; the ports of the suites are their own.
set -uo pipefail
cd "$(dirname "$0")/.."
out=$PWD/$1
mkdir -p "$out"
D=$(mktemp -d)
trap 'rm -rf "$D"' EXIT
if [[ -e /deps ]]; then deps=/deps; else deps=$(readlink -f ../deps); fi
mkdir "$D/pkg"
ln -s "$deps" "$D/deps"
cp -r clever-pkg.toml clever.toml src tests tools "$D/pkg/"
[[ ! -e lean-toolchain ]] || cp lean-toolchain "$D/pkg/"
# A suite is over for its plant with its first WRONG line: its program is ended (the script around it cleans up as after a crash), and it does not walk the rest, which with some plants is minutes of time
# limits. The first plant of each suite in the file runs to its end: only then is a suite found that prints WRONG and still ends with 0. WHOLE=1 lets all of them do so.
# PLANTFILE: another file of plants (tests/listplants.txt).
first() { # LOG PROGRAM: in the background, until it is killed
  while sleep 0.3; do if grep -q '^WRONG ' "$1" 2> /dev/null; then pkill -TERM -f "^$2" || true; fi; done
}
# copylists, listask, ranges: without their second run through PgBouncer. A suite with ":pooled" behind it (listask, ranges): only its cases through PgBouncer
export POOLED=0 CC_C2S=${CC_C2S:-230} CC_S2C=${CC_S2C:-260} CC_MSG=1 CC_MOM=0 CC_TYPED=0 CC_READS=${CC_READS:-0}
red=0 all=0 seen=0
declare -A had=()
while IFS='|' read -r name file suite change; do
  [[ -z $name || $name == \#* ]] && continue
  [[ -n ${PLANTS:-} && ! $name =~ $PLANTS ]] && continue
  seen=$((seen + 1))
  whole=${WHOLE:-0}
  [[ -n ${had[$suite]:-} ]] || whole=1
  had[$suite]=1
  [[ -n ${PART:-} && $((seen % ${PART#* } + 1)) != "${PART% *}" ]] && continue
  all=$((all + 1))
  export POOLED=0
  [[ $suite != *:pooled ]] || { suite=${suite%:pooled}; export POOLED=2; }
  cp "src/$file" "$D/pkg/src/$file"
  perl -0pi -e "$change" "$D/pkg/src/$file"
  log=$out/plant$seen.log
  if cmp -s "src/$file" "$D/pkg/src/$file"; then echo "   WRONG: copy plant $name: its text is not in $file"; continue; fi
  watch=
  # listbytes, listparts, typeslearn and exchange are built by their scripts, from a copy of src/. "exchange:PART": only that part
  own=0
  case $suite in exchange:*) export EXCHANGE_PARTS=${suite#*:}; suite=exchange; own=1 ;; listbytes | listparts | typeslearn) own=1 ;; esac
  if [[ $own == 0 ]] && ! (cd "$D/pkg/tests/$suite" && ../../tools/clever.sh build --no-lock -o "$D/bin/$suite") > "$log" 2>&1; then
    echo "   WRONG: copy plant $name: it does not build: $(tail -1 "$log")"; cp "src/$file" "$D/pkg/src/$file"; continue
  fi
  [[ $whole == 1 || $own == 1 ]] || { first "$log" "$D/bin/$suite/$suite" & watch=$!; }
  if [[ $suite == copyfake ]]; then "$D/pkg/tests/copyfake.sh" "$D/bin/copyfake/copyfake" > "$log" 2>&1 < /dev/null
  elif [[ $own == 1 ]]; then (cd "$D/pkg" && tests/pg.sh "tests/$suite.sh") > "$log" 2>&1 < /dev/null
  else (cd "$D/pkg" && tests/pg.sh "tests/$suite.sh" "$D/bin/$suite/$suite") > "$log" 2>&1 < /dev/null; fi
  s=$?
  [[ -z $watch ]] || { kill "$watch"; wait "$watch"; } 2> /dev/null
  cp "src/$file" "$D/pkg/src/$file"
  if [[ $s == 0 ]]; then echo "   WRONG: copy plant $name: $suite is green"
  elif ! grep -q '^WRONG ' "$log"; then grep -q 'does not build' <<< "$(tail -1 "$log")" || echo "   WRONG: copy plant $name: $suite ended with $s and no WRONG line of its own: $(tail -1 "$log" | cut -c1-120)"
  else
    red=$((red + 1))
    echo "   copy plant $name: red ($suite: $(grep -c '^WRONG ' "$log") lines, $(grep -am1 '^WRONG ' "$log" | cut -c7-140))"
  fi
done < "${PLANTFILE:-tests/copyplants.txt}"
echo "   copy plants: $red of $all red"
[[ $all -gt 0 && $red == "$all" ]]
