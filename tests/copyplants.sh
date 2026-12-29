#!/usr/bin/env bash
# The rules of COPY FROM broken one at a time (tests/copyplants.txt), in a copy of the package: tests/copyplants.sh OUT. The suite of the plant must turn red by a WRONG line, not by a crash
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
export CC_C2S=${CC_C2S:-230} CC_S2C=${CC_S2C:-260} CC_MSG=1 CC_MOM=0 CC_TYPED=0 CC_READS=${CC_READS:-0}
red=0 all=0 seen=0
while IFS='|' read -r name file suite change; do
  [[ -z $name || $name == \#* ]] && continue
  [[ -n ${PLANTS:-} && ! $name =~ $PLANTS ]] && continue
  seen=$((seen + 1))
  [[ -n ${PART:-} && $((seen % ${PART#* } + 1)) != "${PART% *}" ]] && continue
  all=$((all + 1))
  cp "src/$file" "$D/pkg/src/$file"
  perl -0pi -e "$change" "$D/pkg/src/$file"
  log=$out/plant$seen.log
  if cmp -s "src/$file" "$D/pkg/src/$file"; then echo "   WRONG: copy plant $name: its text is not in $file"; continue; fi
  if ! (cd "$D/pkg/tests/$suite" && ../../tools/clever.sh build --no-lock -o "$D/bin/$suite") > "$log" 2>&1; then
    echo "   WRONG: copy plant $name: it does not build: $(tail -1 "$log")"; cp "src/$file" "$D/pkg/src/$file"; continue
  elif [[ $suite == copyfake ]]; then "$D/pkg/tests/copyfake.sh" "$D/bin/copyfake/copyfake" > "$log" 2>&1 < /dev/null
  else (cd "$D/pkg" && tests/pg.sh "tests/$suite.sh" "$D/bin/$suite/$suite") > "$log" 2>&1 < /dev/null; fi
  s=$?
  cp "src/$file" "$D/pkg/src/$file"
  if [[ $s == 0 ]]; then echo "   WRONG: copy plant $name: $suite is green"
  elif ! grep -q '^WRONG ' "$log"; then grep -q 'does not build' <<< "$(tail -1 "$log")" || echo "   WRONG: copy plant $name: $suite ended with $s and no WRONG line of its own: $(tail -1 "$log" | cut -c1-120)"
  else
    red=$((red + 1))
    echo "   copy plant $name: red ($suite: $(grep -c '^WRONG ' "$log") lines, $(grep -m1 '^WRONG ' "$log" | cut -c7-140))"
  fi
done < tests/copyplants.txt
echo "   copy plants: $red of $all red"
[[ $all -gt 0 && $red == "$all" ]]
