#!/usr/bin/env bash
# `clever gate src/api.clvr`, judged by all it says and by how it ended: the five checks pass, each
# said once, `prove` is the only one that refuses, the exit code is the one of that verdict, and the
# laws that are not proven are exactly those of tests/gate.expect (its first line: how many of how
# many). So a gate that was killed, stopped early or lost a proof is a failure.
#   tests/gate.sh DIR        runs the gate; DIR/gate.log, DIR/receipt.json
#   tests/gate.sh DIR fakes  the same judgement of that run's own report, broken in eight ways
#
# The budget: in CleverLang 0.5.0 the search for a proof of the standard library's
# Ord.leTransitive<Bool> does not end and takes all memory, in every program with a derived trait or
# a DateTime. 15 steps for each law (the default is 1500) end it; 16 do not. That leaves 14 laws open
# here that have a proof: Ord.leTransitive of the eleven built-in types, proven in tests/gate/ord.clvr
# over the library's own functions, and three loop invariants of clever-pgwire, proven by its own suite.
#
# Memory: Lean runs once at a time (tools/onelean.pl), and the files of the prover go to the disk, by TMPDIR: where /tmp is in
# memory they count as well, 0.4 GB. So 4 GB are enough; what is checked is the same.
set -uo pipefail
cd "$(dirname "$0")/.."
d=$1
say() { echo "   WRONG: gate: $*"; bad=1; }

judge() { # LOG RECEIPT CODE
  local w
  bad=0
  [[ $3 == 4 ]] || say "ended with $3, wanted 4 (137: killed, most often for want of memory)"
  grep -qE '^declassify +pass ' "$1" || say "the declassify sites differ from tests/declassify.expect"
  for w in declassify unsafe sorry axiom axioms; do
    [[ $(grep -cE "^$w +pass " "$1") == 1 ]] || say "no single line '$w pass'"
  done
  [[ $(grep -E '^refused by: ' "$1") == 'refused by: prove' ]] || say "refused by something else than prove, or no verdict"
  { sed -nE 's/^prove +fail +([0-9]+ of [0-9]+) laws are not proven$/\1/p' "$1"
    perl -0777 -ne 'while (/"name": "([^"]+)",\s*"kind": "[^"]*",\s*"function": [^\n]*,\s*"status": "([^"]*)"/g) { print "$1\n" if $2 !~ /^proven/ }' "$2" | LC_ALL=C sort
  } > "$d/gate.open" 2> /dev/null
  diff tests/gate.expect "$d/gate.open" || say "the laws not proven are not those of tests/gate.expect"
  return $bad
}

if [[ ${2:-} != fakes ]]; then
  rm -f "$d/receipt.json"
  lean=$(perl tools/onelean.pl "$d/onelean") || exit 1
  rm -rf "$d/gatetmp" && mkdir -p "$d/gatetmp" || exit 1
  TMPDIR=$(cd "$d/gatetmp" && pwd) CLEVER_LEAN=$lean CLEVER_SIMP_BUDGET=15 tools/clever.sh gate src/api.clvr --declassify tests/declassify.expect \
    -o "$d/receipt.json" > "$d/gate.log" 2>&1
  judge "$d/gate.log" "$d/receipt.json" $?
  exit
fi

f=$d/gatefakes
rm -rf "$f"
mkdir -p "$f"
wrong=0
for k in whole killed early noaxioms twice refused lost gained noreceipt; do
  cp "$d/gate.log" "$f/log"
  cp "$d/receipt.json" "$f/r"
  code=4
  case $k in
    killed) code=137 ;;
    early) sed -i.b '/^declassify /q' "$f/log" ;;
    noaxioms) sed -i.b '/^axioms /d' "$f/log" ;;
    twice) grep '^unsafe ' "$d/gate.log" >> "$f/log" ;;
    refused) sed -i.b 's/^refused by: prove/refused by: prove, caps/' "$f/log" ;;
    lost) perl -0pi -e 's/("name": "Ord.consistent<Bool>".*?"status": ")proven[^"]*/$1failed/s' "$f/r" ;;
    gained) perl -0pi -e 's/"status": "unproven"/"status": "proven"/' "$f/r" ;;
    noreceipt) rm "$f/r" ;;
  esac
  judge "$f/log" "$f/r" $code > "$f/$k.txt" 2>&1
  r=$?
  if [[ $k == whole ]]; then [[ $r == 0 ]]; else [[ $r != 0 ]]; fi \
    || { echo "   WRONG: gate: $k: the judgement was $r"; wrong=1; }
done
[[ $wrong == 0 ]] && echo "   gate: its own report passes, eight broken ones are failures"
exit $wrong
