#!/usr/bin/env bash
# The pool's book (src/book.clvr, src/bookrules.clvr): tests/book.sh [laws] [cases] [sim] [model] [threads] [plants], all of them without an argument. No server.
#   laws     every law of src/booklaws.clvr is proven, none is vacuous, and the compiler refuses a lock inside a lock (tests/book/nested.clvr)
#   cases    tests/book/cases.clvr: single steps with their exact answers, the limits at their real size
#   sim      tests/book/sim.clvr under `clever sim`: each way to run it (without shut(), shut() early and late; bells for all seats, for some, for none) with SEEDS schedules (default 60) for each of four
#            starts of the dice; then the events that these runs must have seen, all of them
#   model    tests/book/model.pl: random worlds, each answer compared with a model in another language that was written apart from the book, three seeds of MODEL_SECS (4) side by side; and a ring that does not arrive, which it must find
#   threads  tests/book/threads.clvr: the book on real threads with bells of the operating system, callers that are suspended and callers that hold a thread; nobody may be late. THREADS_LONG=1: longer and more ways. Then the bell
#            turned off after the look, which must make somebody late
#   plants   one change of a rule at a time (tests/book/plants.txt): each must turn the single cases, a law or the simulation red. A plant whose text is not found is an error of this script, and red too
# The simulation sees book.clvr with one member more (`audit`, which reads the book under its lock); nothing else differs.
set -uo pipefail
cd "$(dirname "$0")/.."
C=$PWD/tools/clever.sh
OUT=${BOOK_OUT:-out/book}
SEEDS=${SEEDS:-60}
mkdir -p "$OUT"
bad=0
what=${*:-laws cases sim model threads plants}

# a package of the book alone: DIR gets src/ with the two files and the test files given
pkg() {
  local d=$OUT/$1
  shift
  rm -rf "$d"
  mkdir -p "$d/src"
  cp src/book.clvr src/bookrules.clvr "$d/src/"
  local f
  for f in "$@"; do cp "$f" "$d/src/"; done
  printf '[package]\nname = "pgclient"\n' > "$d/clever.toml"
  perl -pi -e 's/^(  fun figures\()/  fun audit(now: U64): U64 = bookAudit(b, now)\n$1/' "$d/src/book.clvr"
}

laws() {
  local log=$OUT/laws.log n p
  mkdir -p "$OUT/laws/src"
  cp src/bookrules.clvr src/booklaws.clvr "$OUT/laws/src/"
  printf '[package]\nname = "pgclient"\n' > "$OUT/laws/clever.toml"
  tools/prove.sh "$PWD/$OUT/laws/src/booklaws.clvr" "$PWD/$OUT/laws.proofs.json" > "$log" 2>&1
  n=$(grep -c '^law ' src/booklaws.clvr)
  p=$(grep -c '^proven' "$log")
  if [[ $n -gt 0 && $n == "$p" ]]; then echo "   book: $p laws proven of $n"; else grep -v '^proven' "$log" | head -40; echo "   WRONG: book: $p laws proven of $n"; bad=1; fi
  (cd "$OUT/laws" && "$C" laws src/booklaws.clvr --vacuity -n 200 --seed 1 > ../vacuity.log 2>&1)
  sed -nE 's/^proven( \([^)]*\))? +([A-Za-z0-9_]+).*/\2/p' "$log" > "$OUT/proven.txt"
  if tools/vacuity.sh "$OUT/vacuity.log" tests/book/vacuity_ok.txt "$OUT/proven.txt" "$OUT/proven.txt" > "$OUT/vac.log" 2>&1; then echo "   book: no law is vacuous"; else cat "$OUT/vac.log"; echo "   WRONG: book: a vacuous law"; bad=1; fi
  pkg nested tests/book/nested.clvr
  perl -pi -e 's/^  fun audit.*\n//' "$OUT/nested/src/book.clvr"
  if "$C" check "$OUT/nested/src/nested.clvr" > "$OUT/nested.log" 2>&1; then echo "   WRONG: book: a member of a locked class takes a lock, and the compiler lets it"; bad=1
  elif grep -q 'no lock is taken inside a lock' "$OUT/nested.log"; then echo "   book: a lock inside a lock is refused: $(head -1 "$OUT/nested.log" | sed 's/^[^ ]* //' | cut -c1-150)"
  else head -5 "$OUT/nested.log"; echo "   WRONG: book: nested.clvr is refused for another reason"; bad=1; fi
}

# the single cases of the package DIR, built and run; prints what they print
runcases() {
  printf '\n[[bin]]\nname = "cases"\nentry = "src/cases.clvr"\n' >> "$OUT/$1/clever.toml"
  (cd "$OUT/$1" && "$C" build --no-lock -o bin > build.log 2>&1) || { cat "$OUT/$1/build.log"; return 1; }
  "$OUT/$1/bin/cases"
}

cases() {
  pkg cases tests/book/cases.clvr
  # the audit of the simulation is not in this package
  perl -pi -e 's/^  fun audit.*\n//' "$OUT/cases/src/book.clvr"
  if runcases cases > "$OUT/cases.log" 2>&1 && grep -q '^cases: [0-9]* checks, 0 wrong$' "$OUT/cases.log"; then echo "   book $(tail -1 "$OUT/cases.log")"
  else grep -v '^ok ' "$OUT/cases.log" | head -20; echo "   WRONG: book: the single cases"; bad=1; fi
}

# one way to run the simulation in DIR: SEEDS SEED SHUTS HANDLES; its last lines on a failure
one() { (cd "$OUT/$1" && "$C" sim src/sim.clvr --entry run --seeds "$2" --expect 0 "$3" "$4" "$5" 2>&1); }

ways="0:0 300:0 2500:0 0:1 1200:1 0:2 600:2"
events=29
sim() {
  pkg sim tests/book/sim.clvr
  local w s log n=0 mask=0 v pids=() i=0
  rm -f "$OUT"/sim.*.log
  for w in $ways; do
    for s in 1 2 3 4; do
      one sim "$SEEDS" "$s" "${w%%:*}" "${w##*:}" > "$OUT/sim.$i.log" &
      pids+=($!)
      i=$((i + 1))
      if [[ ${#pids[@]} == 4 ]]; then wait "${pids[@]}"; pids=(); fi
    done
  done
  wait
  for log in "$OUT"/sim.*.log; do
    if grep -q "^$SEEDS seeds passed" "$log"; then n=$((n + 1)); else head -4 "$log"; bad=1; fi
  done
  if [[ $n == "$i" ]]; then echo "   book sim: $((n * SEEDS)) schedules in $n ways, all of them right"; else echo "   WRONG: book sim: $n of $i ways are right"; fi
  for w in $ways; do
    for s in 1 2 3 4 5 6 7 8 9 10 11 12; do
      v=$(cd "$OUT/sim" && "$C" run src/sim.clvr seen "$s" "${w%%:*}" "${w##*:}" --seed "$s" 2>&1 | tail -1)
      [[ $v =~ ^[0-9]+$ ]] && mask=$((mask | v))
    done
  done
  local miss=""
  for ((v = 0; v < events; v++)); do (((mask >> v) & 1)) || miss="$miss $v"; done
  if [[ -z $miss ]]; then echo "   book sim: all $events events were seen"; else echo "   WRONG: book sim: events never seen:$miss (tests/book/sim.clvr, see(N))"; bad=1; fi
}

# builds tests/book/NAME.clvr in $OUT/NAME, with FLAGS
program() {
  pkg "$1" "tests/book/$1.clvr"
  perl -pi -e 's/^  fun audit.*\n//' "$OUT/$1/src/book.clvr"
  printf '\n[[bin]]\nname = "%s"\nentry = "src/%s.clvr"\n' "$1" "$1" >> "$OUT/$1/clever.toml"
  (cd "$OUT/$1" && "$C" build ${2:-} --no-lock -o bin > build.log 2>&1) || { head -20 "$OUT/$1/build.log"; echo "   WRONG: book: tests/book/$1.clvr does not build"; bad=1; return 1; }
}

model() {
  local s secs=${MODEL_SECS:-4} steps
  program serve --release || return
  for s in 1 2 3; do perl tests/book/model.pl "$OUT/serve/bin/serve" "$s" "$secs" > "$OUT/model.$s.log" 2>&1 & done
  wait
  if [[ $(cat "$OUT"/model.?.log | grep -c '^ok seed') == 3 ]]; then
    steps=$(cat "$OUT"/model.?.log | perl -ne '$w += $1, $n += $2 if /(\d+) worlds, (\d+) steps/; END { print "$n steps in $w worlds" }')
    echo "   book model: $steps, no answer differs"
  else grep -h -A16 -m1 -v '^ok seed' "$OUT"/model.?.log | cut -c1-300 | head -30; echo "   WRONG: book: the model"; bad=1; fi
  if perl tests/book/model.pl "$OUT/serve/bin/serve" 5 6 skipring > "$OUT/model.skip.log" 2>&1 || ! grep -q '^WRONG seed' "$OUT/model.skip.log"; then echo "   WRONG: book: the model does not see a ring that does not arrive"; bad=1
  else echo "   book model: a ring that does not arrive is found: $(head -1 "$OUT/model.skip.log" | sed 's/^WRONG //' | cut -c1-120)"; fi
}

threads() {
  local n=0 all=0 l
  program threads || return
  way() { # WORDS ENV..: one way to run it
    local w=$1
    shift
    all=$((all + 1))
    if l=$(env "$@" timeout 300 "$OUT/threads/bin/threads" 2>&1); then n=$((n + 1)); else echo "$l" | tail -4 | cut -c1-300; echo "   WRONG: book threads: $w"; bad=1; fi
  }
  way "16 suspended and 8 blocking, 4 connections" ROUNDS=6000
  way "one thread" CLEVER_THREADS=1 BLOCKERS=0 ROUNDS=3000
  way "100 and 100 on 2 connections" TASKS=100 BLOCKERS=100 MOST=2 ROUNDS=6000
  way "many dead, many failed logins" DEAD=300 FAIL=100 ROUNDS=600
  way "worlds with a shut in the middle" WORLDS=200 ROUNDS=400 SHUT=1500 HOLD=5
  way "every ring of a blocking caller between his look and his sleep" PLANT=2 ROUNDS=3000
  if [[ ${THREADS_LONG:-0} == 1 ]]; then
    way "16 and 8, long" ROUNDS=40000
    way "two threads" CLEVER_THREADS=2 ROUNDS=20000
    way "no pause between" HOLD=0 MOST=8 DEAD=0 FAIL=0 ROUNDS=200000
    way "many dead, long" DEAD=300 FAIL=100 ROUNDS=3000
    way "2,000 worlds" WORLDS=2000 ROUNDS=400 SHUT=1500 HOLD=5
  fi
  [[ $n == "$all" ]] && echo "   book threads: $n ways, nobody late, never more connections than the maximum"
  # the wrong order: somebody sleeps to his deadline, 2 s here (34: somebody was late). No luck in it, the program waits in the gap for the ring: red each time
  local red=0
  for _ in 1 2 3; do
    l=$(PLANT=1 DL=2000 ROUNDS=3000 timeout 300 "$OUT/threads/bin/threads" 2>&1) || { grep -q 'the first 34$' <<< "$l" && red=$((red + 1)); }
  done
  if [[ $red == 3 ]]; then echo "   book threads: a bell that is turned off after the look makes somebody late, 3 of 3 times: $(grep -o 'late [0-9]*' <<< "$l" | head -1), $(tail -1 <<< "$l")"
  else echo "   WRONG: book threads: the bell turned off after the look, and somebody was late in $red of 3 runs only: $(tail -2 <<< "$l" | cut -c1-300)"; bad=1; fi
}

# is the change in DIR/src/FILE red? Looked for in the single cases, then in the laws (they speak about bookrules.clvr only), then in the simulation. Prints where; 1 when it is nowhere red
red() {
  local d=$1 file=$2 w s hit st
  if [[ $file != sim.clvr ]]; then
    cp tests/book/cases.clvr "$OUT/$d/src/"
    cp "$OUT/$d/src/book.clvr" "$OUT/$d.book"
    perl -pi -e 's/^  fun audit.*\n//' "$OUT/$d/src/book.clvr"
    mv "$OUT/$d/src/sim.clvr" "$OUT/$d.sim"
    st=0
    runcases "$d" > "$OUT/$d.cases" 2>&1 || st=$?
    [[ -x $OUT/$d/bin/cases ]] || { echo "it does not build:" >&2; head -2 "$OUT/$d.cases" >&2; return 1; }
    hit=$(grep -m1 '^WRONG' "$OUT/$d.cases")
    cp "$OUT/$d.book" "$OUT/$d/src/book.clvr"
    mv "$OUT/$d.sim" "$OUT/$d/src/sim.clvr"
    rm "$OUT/$d/src/cases.clvr"
    if [[ -n $hit ]]; then echo "case: ${hit#WRONG }"; return 0; fi
    if [[ $st != 0 ]]; then echo "cases: the program ends with status $st"; return 0; fi
  fi
  if [[ $file == bookrules.clvr ]]; then
    cp "$OUT/$d/src/bookrules.clvr" "$OUT/laws/src/"
    hit=$(cd "$OUT/laws" && "$C" prove src/booklaws.clvr -o ../plant.json 2>&1 | grep -m1 '^FAILED' | awk '{ print $2 }')
    cp src/bookrules.clvr "$OUT/laws/src/"
    if [[ -n $hit ]]; then echo "law $hit"; return 0; fi
  fi
  for w in $ways; do
    for s in 1 2; do
      one "$d" "${PLANT_SEEDS:-25}" "$s" "${w%%:*}" "${w##*:}" > "$OUT/$d.log"
      if ! grep -q 'seeds passed' "$OUT/$d.log"; then
        hit=$(grep -m1 '^seed ' "$OUT/$d.log")
        [[ -n $hit ]] || { echo "it does not run:" >&2; head -2 "$OUT/$d.log" >&2; return 1; }
        echo "sim: shuts ${w%%:*} handles ${w##*:} dice $s, $hit"
        return 0
      fi
    done
  done
  return 1
}

# tests/book/plants.txt, one line: NAME|FILE|PERL CHANGE over the whole file
plants() {
  local name file change red=0 all=0 hit
  mkdir -p "$OUT/laws/src"
  cp src/bookrules.clvr src/booklaws.clvr "$OUT/laws/src/"
  printf '[package]\nname = "pgclient"\n' > "$OUT/laws/clever.toml"
  # what is red without a plant is red with every one, and the plants show nothing: so the book is judged once as it is, and when it is red this is the end
  pkg plant tests/book/sim.clvr
  if hit=$(red plant bookrules.clvr 2> "$OUT/plant.err" < /dev/null) || [[ -s $OUT/plant.err ]]; then
    echo "   WRONG: book plants: red without a plant: $hit $(head -2 "$OUT/plant.err")"
    bad=1
    return
  fi
  echo "   book base: green without a plant"
  while IFS='|' read -r name file change; do
    [[ -z $name || $name == \#* ]] && continue
    # PLANTS: only the ones whose name this pattern fits; PART="I N": the I-th of N parts
    [[ -n ${PLANTS:-} && ! $name =~ $PLANTS ]] && continue
    seen=$((${seen:-0} + 1))
    [[ -n ${PART:-} && $((seen % ${PART#* } + 1)) != "${PART% *}" ]] && continue
    all=$((all + 1))
    pkg plant tests/book/sim.clvr
    cp "$OUT/plant/src/$file" "$OUT/plant.before"
    if ! perl -0pi -e "$change" "$OUT/plant/src/$file" 2> "$OUT/plant.err"; then
      head -3 "$OUT/plant.err"
      echo "   WRONG: plant $name: the change does not run"
      bad=1
    elif cmp -s "$OUT/plant.before" "$OUT/plant/src/$file"; then
      echo "   WRONG: plant $name: its text is not in $file"
      bad=1
    elif hit=$(red plant "$file" 2> "$OUT/plant.err" < /dev/null); then
      red=$((red + 1))
      echo "   plant $name: red ($hit)"
    else
      cat "$OUT/plant.err"
      echo "   WRONG: plant $name: nothing turned red"
      bad=1
    fi
  done < tests/book/plants.txt
  echo "   book plants: $red of $all red"
  [[ $all -gt 0 && $red == "$all" ]] || bad=1
}

for w in $what; do
  case $w in
    laws | cases | sim | model | threads | plants) "$w" ;;
    *) echo "usage: $0 [laws] [cases] [sim] [model] [threads] [plants]"; exit 2 ;;
  esac
done
exit $bad
