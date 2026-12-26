#!/usr/bin/env bash
# The gate: everything that must hold before a commit (README.md, "Build and verify").
#
#   tests/run.sh [--full] [--suite NAME]... [--lane "NAME NAME.."]...
#
# Suites (they do not depend on each other, so they can run side by side, each in a call of its
# own; none given: all of them but bench; --full adds bench and samples more):
#   obligations  `clever check` and `clever fmt --check` of every source and test program;
#                `clever prove` of src/laws.clvr (each law proven, or listed in
#                tests/tested_laws.txt and passing `clever test`; the list names no other law);
#                `clever laws --vacuity`, its log decided by tools/vacuity.sh; no `unsafe`, no
#                export, no @noabort in src/
#   secrets      `clever secrets` of every file; the password and the SCRAM keys appear in
#                src/login.clvr only, and nothing declassifies in src/; `clever lock` of
#                tests/unit (the trust surface of the public API) is current
#   gate         `clever gate src/api.clvr`: the declassify sites, clever-sasl's and clever-kdf's
#                included, are exactly tests/declassify.expect; no unsafe, sorry or axiom
#                (about 3 minutes: the gate proves the dependencies' laws again)
#   parts        what needs no server (tests/parts/parts.clvr, run from a copy of the package)
#   refused      programs the compiler must refuse, each for the reason in tests/refused/WHY
#   live         against PostgreSQL 17 (tests/pg.sh): the README's programs, SCRAM and trust
#                logins, a wrong password, LATIN1, the values of every getter, the wrong programs,
#                the state table
#   tx           the whole state table (10 states, 7 calls), commit() and transaction() rules, savepoints,
#                nesting, a serialization failure, a deadlock and a 40001 at COMMIT run again, and begin() against
#                the scripted server tests/tx/srv3.pl (nothing before the first statement, then BEGIN and the
#                statement before one Sync)
#   cache        the statement cache: the flights of the scripted server compared line by line (off, hit, eviction and
#                Close, 0A000 and 26000 repeated once, not in a transaction, not at Execute, a pooler's announcement, uncached, prepare,
#                a forced collision), the real server (answers, DDL, DEALLOCATE, DISCARD ALL, search_path, rollbacks, keys, limits),
#                20,000 statements on 8 MiB, and the model, table, fixes and second programs with the cache on
#   series       batch, pipeline and script against the real server (21 checks, the cache off and on); seriesmem: 100,000 statements in one batch on 8 MiB
#   seriesx      sizes 1 to 100,000, large answers and parameters, a program that stops reading, a failing batch of many pieces, a lost connection in five shapes, a silent server
#   serieskill   mayHaveRun of batch, pipeline and script against the table, cut after every byte both ways and the server killed
#   seriestx     a series and the transaction around it: every way out of a block (3 kinds x 2 sizes x 8 ways) and the single cases
#   seriesrev    `sr` (a series and transaction(), sizes of unread answers) and `ct` (cuts inside transactions)
#   seriesrev2   programs of the sh (seriescut: a result cut in its rows, the time limit in slow rows, a session killed at the Sync), cp (seriesplace),
#                n3 (seriesn3), fr (seriesfr: 128 or more unread rows), rq (seriesrq: what the requests do while a long answer is read), mx (seriesmx: the cache in a mix), and seriescache (the messages sent by a
#                series with the cache: hits, Parse, forgotten entries) and seriesend (how a series ends)
#   seriesmodel  random batches and pipelines against a model, the cache off and on, in transaction() too; results of 0 to 2,000 rows left at a random row in six ways; singles, prepare(),
#                uncached() and DEALLOCATE ALL between the series, the hits counted
#   bytes        the messages of 30 mixed calls without a series, dumped (to compare with another build)
#   Every suite that counts cases fails when it saw fewer lines of the expected form than it should (`need`).
#   model        random calls against a model of the state table and of the data, 4 seeds;
#                `ok()` looks at nothing, a misfit after a seen failure is a new failure
#   kill         mayHaveRun against the table: the connection cut after every byte to the server and to
#                the client, or the session killed, for nine kinds of statement
#   rows         the scripted server tests/rows/srv2.pl: rows read in several calls of pgwire_rows between
#                notices, compared value by value; one(); 2049 to 65535 columns; time limits with slow,
#                endless notices and endless rows 
#   many         100,000 queries by one() on a heap of 8 MiB, rows of a megabyte among them
#   faults       against the scripted server (tests/fake): the answer cut after every byte, one
#                byte at a time, stalls, silence at the connection, in the login and in a
#                result, a server that never reads, 8 MiB of notices before it reads, hostile
#                SCRAM iteration counts, a FATAL while idle, a reply nobody asked for, no
#                plaintext()
#   bench        client CPU for 5 million rows, the median of 13 paired ratios (rounds in changing order):
#                the cursor at most 1.15 times the hand-written loop WITH a deadline (poller, clock),
#                with a text copied at most 2.1 times the old loop (no deadline); the old ratio, cursor
#                to the old loop, is printed as information every time (a failure otherwise)
#
# No option: the short run. Five lanes run side by side (the first: obligations, secrets, cachekill, pooler, series, seriesx, serieskill, seriestx ..; see the list `lanes` below:
# suites without tight time bounds, each with its own server on its own port and data directory, its own build
# directory and its own log), then live, tx, rows, faults and cachebench one after the other (rows and faults have time bounds, live
# and tx time cases). --full adds `gate` to the first lane (it proves the dependencies' laws again: 2 minutes) and, at the
# end, bench, which needs the machine to itself. `--lane "a b"` (repeated) runs those lanes side by side and nothing else:
# a lane that fails turns the run red, whatever the other does (its log is in out/test/lane.N.log).
#
# Heavy steps take the host lock (tools/heavy.sh). CLEVER_TV=strict: a function the translation
# validator rejects is an error. Needs initdb, postgres and psql on PATH, and taskset for bench.
# Programs that handle secrets are built with --cgu 1: CleverLang 0.4.2 fails to build an
# executable with a secret computation in more than one codegen unit ("use of undefined value
# '@clv.stack.scrub'"). Expected values never come from the code under test: they are the
# documentation's, the SQL's and the scripted server's own bytes.
set -euo pipefail
cd "$(dirname "$0")/.."
export CLEVER_TV=strict
C=tools/clever.sh
OUT=out/test
mkdir -p "$OUT"
# a generated *.proofs.json in src/ makes `clever test` skip the laws it lists: it must not be there
if ls src/*.proofs.json > /dev/null 2>&1; then echo "FAIL: src/ holds a generated proofs file ($(ls src/*.proofs.json | tr '\n' ' ')): remove it"; exit 1; fi
fail() { echo "FAIL: $*"; exit 1; }
# need FILE REGEX MIN WHAT: a suite that ran fewer cases than it should is red (a count that decides something comes from lines that were really there)
need() { local n; n=$(grep -cE "$2" "$1" || true); [[ $n -ge $3 ]] || fail "$4: $n lines of the form $2 where $3 are due"; }
step() { echo "== $* [${SECONDS}s]"; }
lap() { echo "   [${SECONDS}s since the start]"; }
full=0
suites=()
lanes=()
while [[ $# -gt 0 ]]; do
  case $1 in
    --full) full=1 ;;
    --suite) shift; suites+=("${1:?a suite name}") ;;
    --lane) shift; lanes+=("${1:?suite names}") ;;
    *) fail "usage: tests/run.sh [--full] [--suite NAME]... [--lane \"NAME NAME..\"]..." ;;
  esac
  shift
done
default=0
if [[ ${#suites[@]} == 0 && ${#lanes[@]} == 0 ]]; then
  default=1
  # the lanes are balanced by time (seconds, on the quiet ARM64 runner, each lane alone with the other: about 200 and 190); series, seriesx, serieskill, seriestx, seriesrev, seriesmodel, seriesmem and bytes are the earlier part
  if [[ $full == 1 ]]; then lanes=("obligations secrets gate cachekill pooler series seriesx serieskill seriestx smallkill cache cachetx" "parts refused model getters many kill seriesrev seriesrev2 seriesmodel smallmodel seriesmem bytes" "serieskept smallkept seriesclose serieshg" "seriesmc seriesnu serieskp seriespb seriesk2 smallk2" "seriesdc seriesexits serieswk seriesen seriesnn seriessw seriesbf seriesd2 seriesfp serieshp seriess1 seriesrf seriesrb seriesal seriesidle serieslate serieseight seriesbuf seriesnine serieswall seriesf1 serieslow seriesw1 seriespieces seriesfail smallwk"); else lanes=("obligations secrets cachekill pooler series seriesx serieskill seriestx smallkill cache cachetx" "parts refused model getters many kill seriesrev seriesrev2 seriesmodel smallmodel seriesmem bytes" "serieskept smallkept seriesclose serieshg" "seriesmc seriesnu serieskp seriespb seriesk2 smallk2" "seriesdc seriesexits serieswk seriesen seriesnn seriessw seriesbf seriesd2 seriesfp serieshp seriess1 seriesrf seriesrb seriesal seriesidle serieslate serieseight seriesbuf seriesnine serieswall seriesf1 serieslow seriesw1 seriespieces seriesfail smallwk"); fi
  suites=(live tx rows faults cachebench)
  [[ $full == 1 ]] && suites+=(bench)
fi
SRCS=$(ls src/*.clvr)
TESTS=$(ls tests/*/*.clvr)
nlaw=20; [[ $full == 1 ]] && nlaw=300

build() { # DIR [--release]: a test program of tests/DIR, built into out/test/DIR (or into $BOUT/DIR: the suites that run beside another one)
  local d=$1 o=${BOUT:-$OUT}
  shift
  mkdir -p "$o"
  (cd "tests/$d" && "../../$C" build --no-lock --cgu 1 "$@" -o "../../$o/$d") > "$o/$d.build.log" 2>&1 \
    || { cat "$o/$d.build.log"; fail "clever build tests/$d"; }
}

suite_obligations() {
  step "obligations"
  for f in $SRCS; do $C check "$f" > /dev/null || fail "clever check $f"; done
  lap
  $C fmt --check $SRCS $TESTS || fail "clever fmt --check: run clever fmt on the files above"
  $C check tests/unit/surface.clvr > /dev/null || fail "clever check tests/unit/surface.clvr"
  lap
  rm -rf out/prove-cache
  : > "$OUT/tested.txt"
  : > "$OUT/held.txt"
  : > "$OUT/proven.txt"
  lap
  local f=src/laws.clvr log=$OUT/laws.prove.log tested=0 law nlaws nproven vs=0
  tools/heavy.sh tools/prove.sh "$f" "$OUT/laws.proofs.json" 2>&1 | grep -v 'pgrep: command not found' > "$log" || true
  if grep -Eq '^(FAILED|failed)|^prove: killed' "$log"; then cat "$log"; fail "a proof of $f fails"; fi
  for law in $(grep -E '^unproven' "$log" | awk '{print $2}'); do
    grep -q "^$f $law\( \|$\)" tests/tested_laws.txt || fail "$f: law $law is neither proven nor in tests/tested_laws.txt"
    $C test "$f" --law "$law" --n "$nlaw" > "$OUT/test.log" 2>&1 \
      || { cat "$OUT/test.log"; fail "$f: law $law fails its test (tests/tested_laws.txt)"; }
    echo "$law" >> "$OUT/held.txt"
    echo "$f $law" >> "$OUT/tested.txt"
    tested=$((tested + 1))
  done
  nlaws=$(sed -n 's/^\([0-9][0-9]*\) laws;.*/\1/p' "$log")
  nproven=$(grep -c '^proven' "$log" || true)
  sed -nE 's/^proven( \([^)]*\))? +([A-Za-z0-9_]+).*/\2/p' "$log" | tee -a "$OUT/held.txt" > "$OUT/proven.txt"
  [[ $((nproven + tested)) == "${nlaws:-0}" ]] || fail "$f: ${nlaws:-0} laws, but $nproven proven and $tested tested"
  grep -v '^#' tests/tested_laws.txt | awk '{ print $1, $2 }' | sort | diff -u - <(sort "$OUT/tested.txt") \
    || fail "tests/tested_laws.txt lists a law that is proven or gone"
  echo "   $f: $nproven laws proven, $tested tested"
  lap
  # the vacuity run of the whole program also runs every law of the dependencies (about 100 s):
  # the laws only reach options.clvr and rules.clvr, which have no imports, so they run alone
  rm -rf "$OUT/lawpkg"
  mkdir -p "$OUT/lawpkg/src"
  cp src/options.clvr src/rules.clvr src/laws.clvr "$OUT/lawpkg/src/"
  printf '[package]\nname = "pgclient"\n' > "$OUT/lawpkg/clever.toml"
  (cd "$OUT/lawpkg" && "../../../$C" laws src/laws.clvr --vacuity -n 100 --seed 1 > ../vacuity.log 2>&1) || vs=$?
  [[ $vs == 0 || $vs == 4 ]] || { cat "$OUT/vacuity.log"; fail "clever laws --vacuity $f: exit $vs"; }
  tools/vacuity.sh "$OUT/vacuity.log" tests/vacuity_ok.txt "$OUT/proven.txt" "$OUT/held.txt" \
    || fail "a vacuous law of $f (tests/vacuity_ok.txt, tools/vacuity.sh)"
  [[ ! -s tests/noabort.expect ]] || fail "tests/noabort.expect must be empty: there are no exports"
  if grep -nE '^(@noabort|export )' $SRCS; then fail "an export or @noabort in src/: this is an I/O library"; fi
  if grep -nE '\bunsafe\b' $SRCS | grep -vE '^[^:]+:[0-9]+:\s*//'; then fail "unsafe in src/"; fi
  echo "   no export, no @noabort, no unsafe"
  lap

}

suite_secrets() {
  step "secrets"
  for f in $SRCS; do
    $C secrets "$f" > "$OUT/secrets.log" 2>&1 || { cat "$OUT/secrets.log"; fail "clever secrets $f"; }
  done
  # only login.clvr has a function with a secret parameter or a secret local, and only the
  # dependencies declassify (clever-sasl's two sites and clever-kdf's, tests/declassify.expect)
  if grep -nE 'Secret<|declassify' $SRCS | grep -vE '^[^:]+:[0-9]+:\s*//' | grep -v '^src/login.clvr:'; then
    fail "a secret type or a declassify outside src/login.clvr"
  fi
  if grep -nE 'declassify\(' src/login.clvr | grep -vE '^[^:]+:[0-9]+:\s*//'; then fail "declassify in src/login.clvr"; fi
  echo "   clever secrets clean; no secret and no declassify outside src/login.clvr and the dependencies"

  step "clever.lock is current"
  [[ -f tests/unit/clever.lock ]] || fail "tests/unit/clever.lock is missing: read the package, then clever lock tests/unit --accept"
  if ! $C lock tests/unit > "$OUT/lock.log" 2>&1; then
    grep -qv '^toolchain:' "$OUT/lock.log" && { cat "$OUT/lock.log"; fail "clever.lock differs from the package: read the difference, then clever lock tests/unit --accept"; }
    echo "   note: the compiler differs from the one clever.lock was accepted with"
  fi
  echo "   tests/unit/clever.lock's pgclient surface matches"
}

# the declassify sites of the whole program, dependencies included (about 3 minutes: the gate proves
# their laws again, and says `prove fail` for two ensures of clever-pgwire that it shows unproven
# from outside, docs/AGENT_NOTES.md)
suite_gate() {
  step "gate: the declassify sites"
  $C gate src/api.clvr --declassify tests/declassify.expect -o "$OUT/receipt.json" > "$OUT/gate.log" 2>&1 || true
  grep -qE '^declassify +pass ' "$OUT/gate.log" \
    || { cat "$OUT/gate.log"; fail "the declassify sites differ from tests/declassify.expect"; }
  for w in unsafe sorry axiom axioms; do
    grep -qE "^$w +pass " "$OUT/gate.log" || { cat "$OUT/gate.log"; fail "clever gate: $w"; }
  done
  echo "   $(wc -l < tests/declassify.expect | tr -d ' ') audited declassify sites, all in clever-sasl and clever-kdf; no unsafe, sorry or axiom"
}

suite_parts() {
  step "parts: what needs no server"
  tests/parts.sh > "$OUT/parts.log" 2>&1 || { cat "$OUT/parts.log"; fail "tests/parts"; }
  echo "   $(tail -1 "$OUT/parts.log")"
  tests/benchrule.sh || fail "the benchmark's rule for measuring again"
  echo "   bench rule: 7 cases decided as ruled"
}

suite_refused() {
  step "refused programs"
  tests/refused.sh > "$OUT/refused.log" 2>&1 || { cat "$OUT/refused.log"; fail "a refused program"; }
  echo "   $(grep -c '^refused' "$OUT/refused.log") programs refused, each for its reason"
}

suite_live() {
  step "live: PostgreSQL 17"
  build live & build wrong & build table & build fixes & build second & tests/programs.sh build "$OUT" & wait
  [[ -x $OUT/live/live && -x $OUT/wrong/wrong && -x $OUT/table/table && -x $OUT/second/second && -x $OUT/programs/bin-p3/p3 ]] \
    || fail "a live test program did not build"
  PGLOGLEVEL=debug1 tests/pg.sh tests/live.sh "$OUT" || fail "the live suite"
}

suite_rows() {
  step "rows: the scripted server (tests/rows, srv2.pl)"
  build rows
  tests/rows.sh "$OUT/rows/rows" > "$OUT/rows.log" 2>&1 || { cat "$OUT/rows.log" | head -40; fail "tests/rows"; }
  grep "^   rows" "$OUT/rows.log"
}

suite_tx() {
  step "tx: transactions: the state table, the rules, the races, begin() against the scripted server"
  build tx & build trand & build gh & wait
  PGPORT=5437 tests/pg.sh tests/tx.sh "$OUT/tx/tx" > "$OUT/tx.log" 2>&1 || { cat "$OUT/tx.log" | head -60; fail "tests/tx"; }
  grep "^   tx" "$OUT/tx.log"
}

suite_getters() {
  step "getters: every getter against every type, width and value (decoder)"
  build getters
  tests/getters.sh "$OUT/getters/getters" > "$OUT/getters.log" 2>&1 || { cat "$OUT/getters.log" | head -40; fail "tests/getters"; }
  cat "$OUT/getters.log"
}

suite_cache() {
  step "cache: the statement cache: the scripted server, the real server, and the suites' own programs with the cache on"
  build cache & build model & build fixes & build second & build table & wait
  PGPORT=5438 tests/pg.sh tests/cache.sh "$OUT/cache/cache" > "$OUT/cache.log" 2>&1 || { cat "$OUT/cache.log" | head -60; fail "tests/cache"; }
  grep "^   cache" "$OUT/cache.log"
  need "$OUT/cache.log" '^   cache [A-Za-z0-9-]+: ok( |$)' 38 "cache (scripted scenarios)"
  need "$OUT/cache.log" '^   cache (live|types|mem): [0-9]+ checks, 0 wrong' 3 "cache (live, types, mem)"
  # the programs of other suites with the cache on: the answers must be the same
  PGPORT=5439 CPG_CACHE=3 tests/pg.sh tests/cachesuites.sh "$OUT" > "$OUT/cache.suites.log" 2>&1 || { cat "$OUT/cache.suites.log" | head -30; fail "the suites' own programs with the cache on"; }
  grep "^   " "$OUT/cache.suites.log"
}

suite_series() {
  step "series: batch, pipeline and script: the real server, the cache off and on"
  build series
  PGPORT=5441 tests/pg.sh tests/series.sh "$OUT/series/series" > "$OUT/series.log" 2>&1 || { cat "$OUT/series.log" | head -60; fail "tests/series"; }
  grep "^   series" "$OUT/series.log"
  need "$OUT/series.log" '^   series live \(cache [03]\): 21 checks, 0 wrong' 2 "series"
}

suite_seriesmc() {
  step "seriesmc: PREPARE TRANSACTION without a block, a COMMIT that fails in a block, a script that fails with 40001, every way out, close() too"
  build seriesmc
  PGPORT=5470 tests/pg.sh tests/seriesr5.sh mc "$OUT/seriesmc/seriesmc" > "$OUT/seriesmc.sh.log" 2>&1 || { cat "$OUT/seriesmc.sh.log" | head -40; fail "tests/seriesmc"; }
  grep "^   seriesmc" "$OUT/seriesmc.sh.log"
  need "$OUT/seriesmc.sh.log" '^   seriesmc: [0-9]+ lines, HIDDEN 0, false with an empty err\(\) and a row kept 0' 1 "seriesmc"
}
suite_seriesnu() {
  step "seriesnu: the reading loop over a pipeline that fails with 40001, without err() between the results, then finish(), rollback(), exec()"
  build seriesnu
  PGPORT=5471 tests/pg.sh tests/seriesr5.sh nu "$OUT/seriesnu/seriesnu" > "$OUT/seriesnu.sh.log" 2>&1 || { cat "$OUT/seriesnu.sh.log" | head -40; fail "tests/seriesnu"; }
  grep "^   seriesnu" "$OUT/seriesnu.sh.log"
  need "$OUT/seriesnu.sh.log" '^   seriesnu: 42 cases, HIDDEN [0-9]+; HIDDEN after the exceptions: 0' 1 "seriesnu"
}
suite_serieskp() {
  step "serieskp: fixed cases of what was kept, the server's bytes cut after 1 to 420, four ways that end by rollback()"
  build serieskp
  PGPORT=5472 tests/pg.sh tests/seriesr5.sh kp "$OUT/serieskp/serieskp" > "$OUT/serieskp.sh.log" 2>&1 || { cat "$OUT/serieskp.sh.log" | head -40; fail "tests/serieskp"; }
  grep "^   serieskp" "$OUT/serieskp.sh.log"
  need "$OUT/serieskp.sh.log" 'HIDDEN 0' 4 "serieskp (every way, HIDDEN 0)"
}
suite_seriespb() {
  step "seriespb: the BEGIN of begin() or transaction() cancelled in the server, a pipeline, a block, single calls"
  build seriespb
  PGPORT=5473 tests/pg.sh tests/seriesr5.sh pb "$OUT/seriespb/seriespb" > "$OUT/seriespb.sh.log" 2>&1 || { cat "$OUT/seriespb.sh.log" | head -40; fail "tests/seriespb"; }
  grep "^   seriespb" "$OUT/seriespb.sh.log"
  need "$OUT/seriespb.sh.log" 'HIDDEN 0$' 6 "seriespb (six ways, HIDDEN 0)"
}
suite_seriesk2() {
  step "seriesk2: test k2: 50 kinds of statement, 1 to 166 of them, 11 contexts, half without err() between the results; no cut, cut to the server, cut to the client, the session killed"
  build seriesk2
  local rounds=60 seeds="1"
  [[ $full == 1 ]] && { rounds=1200; seeds="1 2"; }
  PGPORT=5474 tests/pg.sh tests/seriesk2.sh "$OUT/seriesk2/seriesk2" $rounds $seeds > "$OUT/seriesk2.sh.log" 2>&1 || { cat "$OUT/seriesk2.sh.log" | head -60; fail "tests/seriesk2"; }
  grep "^   seriesk2" "$OUT/seriesk2.sh.log"
  need "$OUT/seriesk2.sh.log" 'HIDDEN [0-9]+, false' 12 "seriesk2 (3 kinds x 4 modes)"
  need "$OUT/seriesk2.sh.log" 'retryable [0-9]+ of which wrong 0, HIDDENRB 0' 4 "seriesk2 (4 modes: no wrong isRetryable(), no HIDDENRB)"
}

suite_seriesdc() {
  step "seriesdc: a BEGIN that fails, close() with the last result open, a float taken for text with a failure of the server, an unseen failure of another kind, PREPARE TRANSACTION with a name in use"
  build seriesdc
  PGPORT=5475 tests/pg.sh tests/seriesdc.sh "$OUT/seriesdc/seriesdc" > "$OUT/seriesdc.sh.log" 2>&1 || { cat "$OUT/seriesdc.sh.log" | head -40; fail "tests/seriesdc"; }
  grep "^   seriesdc" "$OUT/seriesdc.sh.log"
  need "$OUT/seriesdc.sh.log" '^   seriesdc: [0-9]+ tagged lines, 0 BAD, HIDDEN or EMPTY; sections: 7 of 7, end line 1' 1 "seriesdc"
}
suite_seriesexits() {
  step "seriesexits: one enumeration over the exits of a series: every exit x every phase x 3 kinds x 3 contexts x 3 lists, the table of states as the oracle"
  build seriesexits
  PGPORT=5476 tests/pg.sh tests/seriesexits.sh "$OUT/seriesexits/seriesexits" > "$OUT/seriesexits.sh.log" 2>&1 || { cat "$OUT/seriesexits.sh.log" | head -40; fail "tests/seriesexits"; }
  grep "^   seriesexits" "$OUT/seriesexits.sh.log"
  need "$OUT/seriesexits.sh.log" 'seriesexits: [0-9]+ cases, HIDDEN 0, EMPTY 0, UNUSABLE 0, SLOW 0' 1 "seriesexits"
  need "$OUT/seriesexits.sh.log" 'seriesexits steps: [0-9]+ cases of [0-9]+ each with every public call after its exit, 0 hung, 0 wrong' 1 "seriesexits steps"
}

suite_serieswk() {
  step "serieswk: random walks over the whole API; no cut, a BEGIN that fails, the connection ends while a rest waits, cuts, the session killed (a point in the walk). The six modes run side by side, each with a PostgreSQL and ports of its own, three at a time"
  build serieswk
  local rounds=60 seeds="1" modes=(0 x w c s n) i=0 m pids=() bad=0
  [[ $full == 1 ]] && { rounds=1200; seeds="1 2"; }
  [[ -n ${WK_SEEDS:-} ]] && seeds=$WK_SEEDS
  [[ -n ${WK_ROUNDS:-} ]] && rounds=$WK_ROUNDS
  for m in "${modes[@]}"; do
    # (the ports: PGPORT, +300, +301, +302 of one run are 5 apart from the next run's)
    WK_MODES=$m PGPORT=$((5600 + 5 * i)) tests/pg.sh tests/serieswk.sh "$OUT/serieswk/serieswk" $rounds $seeds > "$OUT/serieswk.sh.$m.log" 2>&1 &
    pids+=($!)
    i=$((i + 1))
    # not more at once than the CPUs carry
    [[ $((i % ${WK_PAR:-3})) != 0 ]] || { wait "${pids[@]}" || true; pids=(); }
  done
  wait "${pids[@]}" 2> /dev/null || true
  : > "$OUT/serieswk.sh.log"
  for m in "${modes[@]}"; do cat "$OUT/serieswk.sh.$m.log" >> "$OUT/serieswk.sh.log"; done
  grep -a "^   serieswk" "$OUT/serieswk.sh.log" | grep -v "^   serieswk mode [0-9a-z]: $" || true
  grep -a "STOPPED\|NO SUMMARY\|WRONG" "$OUT/serieswk.sh.log" | head -10 || true
  for m in "${modes[@]}"; do grep -aq "^   serieswk: " "$OUT/serieswk.sh.$m.log" || { cat "$OUT/serieswk.sh.$m.log" | head -30; bad=1; }; done
  [[ $bad == 0 ]] || fail "tests/serieswk"
  if grep -aq "NO SUMMARY\|STOPPED" "$OUT/serieswk.sh.log"; then fail "tests/serieswk: a run was stopped"; fi
  need "$OUT/serieswk.sh.log" 'SILENT 0 HIDDEN 0 RETRY 0 EMPTY 0 STUCK 0 SLOW 0 OTHER [0-9]+' $((6 * $(echo $seeds | wc -w))) "serieswk (6 modes, every seed)"
}

suite_seriesen() {
  step "seriesen: the server ends the session inside a series that is led out; then err(), finish(), skip(), another series: no call may turn for ever"
  build seriesen
  PGPORT=5478 tests/pg.sh tests/seriesen.sh "$OUT/seriesen/seriesen" > "$OUT/seriesen.sh.log" 2>&1 || { cat "$OUT/seriesen.sh.log" | head -40; fail "tests/seriesen"; }
  grep "^   seriesen" "$OUT/seriesen.sh.log"
  need "$OUT/seriesen.sh.log" '^   seriesen: [0-9]+ sequences, 0 never returned, 0 ended by the wall' 1 "seriesen"
}

suite_seriesnn() {
  step "seriesnn: a FATAL inside a series that transaction() ends, [ROLLBACK, CALL p()] with a CALL or a DO that commits and whose session ends: the rows kept must not hide behind mayHaveRun false"
  build seriesnn
  PGPORT=5479 tests/pg.sh tests/seriesnn.sh "$OUT/seriesnn/seriesnn" > "$OUT/seriesnn.sh.log" 2>&1 || { cat "$OUT/seriesnn.sh.log" | head -40; fail "tests/seriesnn"; }
  grep "^   seriesnn" "$OUT/seriesnn.sh.log"
  need "$OUT/seriesnn.sh.log" '^   seriesnn: 336 cases, HIDDEN 0' 1 "seriesnn"
}

suite_seriessw() {
  step "seriessw: a failure of the client's and one of the server's in the same statement of a batch or script: finish() must not say true when the server undid the batch, and the server's error must be shown"
  build seriessw
  PGPORT=5480 tests/pg.sh tests/seriessw.sh "$OUT/seriessw/seriessw" > "$OUT/seriessw.sh.log" 2>&1 || { cat "$OUT/seriessw.sh.log" | head -40; fail "tests/seriessw"; }
  grep "^   seriessw" "$OUT/seriessw.sh.log"
  need "$OUT/seriessw.sh.log" '^   seriessw: [0-9]+ cases, 0 TRUE BUT NOTHING KEPT, EMPTY or HIDDEN' 1 "seriessw"
}

suite_seriesbf() {
  step "seriesbf: the connection is USED after the BEGIN of begin() failed: an INSERT and commit() in front of a batch, a pipeline, a script and a single call: the block stays failed, nothing is kept"
  build seriesbf
  PGPORT=5481 tests/pg.sh tests/seriesbf.sh "$OUT/seriesbf/seriesbf" > "$OUT/seriesbf.sh.log" 2>&1 || { cat "$OUT/seriesbf.sh.log" | head -40; fail "tests/seriesbf"; }
  grep "^   seriesbf" "$OUT/seriesbf.sh.log"
  need "$OUT/seriesbf.sh.log" '^   seriesbf: 12 cases, 0 wrong' 1 "seriesbf"
}

suite_seriesd2() {
  step "seriesd2: two calls after the phases 5 and 6 of a series (the large piece that waits while the connection ends, err() read, then any starting call); phases 0 to 4 count 'rollback() true' with rows kept as HIDDEN, which is accepted (rollback() undoes nothing of a series outside a transaction), so they are not run"
  build seriesd2
  # phases 5 and 6 side by side, each with a server, a proxy and a log of its own (one after the other they take 15 minutes on the x86-64 machine)
  mkdir -p "$OUT/seriesd2b"
  cp "$OUT/seriesd2/seriesd2" "$OUT/seriesd2b/seriesd2"
  local b r=0
  PGPORT=5499 tests/pg.sh tests/seriesd2.sh "$OUT/seriesd2b/seriesd2" 6 7 > "$OUT/seriesd2b.sh.log" 2>&1 &
  b=$!
  PGPORT=5482 tests/pg.sh tests/seriesd2.sh "$OUT/seriesd2/seriesd2" 5 6 > "$OUT/seriesd2.sh.log" 2>&1 || r=1
  wait "$b" || r=1
  cat "$OUT/seriesd2b.sh.log" >> "$OUT/seriesd2.sh.log"
  [[ $r == 0 ]] || { cat "$OUT/seriesd2.sh.log" | head -80; fail "tests/seriesd2"; }
  grep "^   seriesd2" "$OUT/seriesd2.sh.log"
  need "$OUT/seriesd2.sh.log" 'HIDDEN 0 BAD 0 UNUSABLE 0' 8 "seriesd2 (phases 5 and 6, 8 lines)"
}

suite_seriesfp() {
  step "seriesfp: the server's error of a pipeline statement, then the end of the connection with or without a FATAL, before or after its ReadyForQuery; a later statement is kept"
  build seriesfp
  PGPORT=5483 tests/pg.sh tests/seriesfp.sh "$OUT/seriesfp/seriesfp" > "$OUT/seriesfp.sh.log" 2>&1 || { cat "$OUT/seriesfp.sh.log" | head -40; fail "tests/seriesfp"; }
  grep "^   seriesfp" "$OUT/seriesfp.sh.log"
  need "$OUT/seriesfp.sh.log" 'seriesfp: [0-9]+ cases, HIDDEN 0, EMPTY 0' 1 "seriesfp"
}

suite_serieshp() {
  step "serieshp: a failure of the client's at place i and one of the server's at place j, every order, seen and unseen: what is handed out against what was kept"
  build serieshp
  PGPORT=5484 tests/pg.sh tests/serieshp.sh "$OUT/serieshp/serieshp" > "$OUT/serieshp.sh.log" 2>&1 || { cat "$OUT/serieshp.sh.log" | head -40; fail "tests/serieshp"; }
  grep "^   serieshp" "$OUT/serieshp.sh.log"
  need "$OUT/serieshp.sh.log" 'serieshp: [0-9]+ cases, 0 tagged' 1 "serieshp"
}

suite_seriess1() {
  step "seriess1: a handle that sent work and whose copy took over says mayHaveRun true; a handle with nothing open says false"
  build seriess1
  PGPORT=5485 tests/pg.sh tests/seriess1.sh "$OUT/seriess1/seriess1" > "$OUT/seriess1.sh.log" 2>&1 || { cat "$OUT/seriess1.sh.log" | head -40; fail "tests/seriess1"; }
  grep "^   seriess1" "$OUT/seriess1.sh.log"
  need "$OUT/seriess1.sh.log" '^   seriess1: kind' 9 "seriess1 (9 cases)"
}

suite_seriesrf() {
  step "seriesrf: a start refused for an unseen failure that is only a counter (a getter), setTimeout(0) or the server's: finish(), nextResult(), endResult() never false with ok() true and an empty err()"
  build seriesrf
  PGPORT=5486 tests/pg.sh tests/seriesrf.sh "$OUT/seriesrf/seriesrf" > "$OUT/seriesrf.sh.log" 2>&1 || { cat "$OUT/seriesrf.sh.log" | head -40; fail "tests/seriesrf"; }
  grep "^   seriesrf" "$OUT/seriesrf.sh.log"
  need "$OUT/seriesrf.sh.log" '^   seriesrf: 27 cases ok, 0 EMPTY' 1 "seriesrf"
}

suite_seriesrb() {
  step "seriesrb: after err() and rollback() true the connection takes the next call: a pipeline whose first statement fails, in a block and outside one, one and two failing statements"
  build seriesrb
  PGPORT=5487 tests/pg.sh tests/seriesrb.sh "$OUT/seriesrb/seriesrb" > "$OUT/seriesrb.sh.log" 2>&1 || { cat "$OUT/seriesrb.sh.log" | head -40; fail "tests/seriesrb"; }
  grep "^   seriesrb" "$OUT/seriesrb.sh.log"
  need "$OUT/seriesrb.sh.log" '^   seriesrb: 14 cases, 0 wrong' 1 "seriesrb"
}

suite_seriesal() {
  step "seriesal: alive() on a connection whose session ended, finish() after transaction() returned false, a lost ROLLBACK after an old series: what it prints against the lines that were read"
  build seriesal
  PGPORT=5488 tests/pg.sh tests/seriesal.sh "$OUT/seriesal/seriesal" > "$OUT/seriesal.sh.log" 2>&1 || { cat "$OUT/seriesal.sh.log" | head -40; fail "tests/seriesal"; }
  grep "^   seriesal" "$OUT/seriesal.sh.log"
  need "$OUT/seriesal.sh.log" '^   seriesal: 8 lines, all as expected' 1 "seriesal"
}

suite_seriesidle() {
  step "seriesidle: a call without a time limit that waits for the server for seconds ends well, as a query, a batch, a pipeline and a script, and never by the wall (a healthy connection cannot reach it)"
  build seriesidle
  PGPORT=5489 tests/pg.sh tests/seriesidle.sh "$OUT/seriesidle/seriesidle" > "$OUT/seriesidle.sh.log" 2>&1 || { cat "$OUT/seriesidle.sh.log" | head -40; fail "tests/seriesidle"; }
  grep "^   seriesidle" "$OUT/seriesidle.sh.log"
  need "$OUT/seriesidle.sh.log" '^   seriesidle: idle: 0 wrong' 1 "seriesidle"
}

suite_seriesidlew() {
  step "seriesidlew: seriesidle in the build in which every wait returns at once (only for builds with a planted defect): every call without a limit must END BY THE WALL, quickly"
  build seriesidle
  IDLE_WALL=1 PGPORT=5489 tests/pg.sh tests/seriesidle.sh "$OUT/seriesidle/seriesidle" > "$OUT/seriesidlew.sh.log" 2>&1 || { cat "$OUT/seriesidlew.sh.log" | head -40; fail "tests/seriesidlew"; }
  grep "^   seriesidle" "$OUT/seriesidlew.sh.log"
  need "$OUT/seriesidlew.sh.log" '^   seriesidle: idle: 0 wrong' 1 "seriesidlew"
}

suite_serieslate() {
  step "serieslate: the server's error behind a failure of the client's is not dropped: in the same statement it takes the place with the client's hint, in a later statement finish() says it"
  build serieslate
  PGPORT=5491 tests/pg.sh tests/serieslate.sh "$OUT/serieslate/serieslate" > "$OUT/serieslate.sh.log" 2>&1 || { cat "$OUT/serieslate.sh.log" | head -40; fail "tests/serieslate"; }
  grep "^   serieslate" "$OUT/serieslate.sh.log"
  need "$OUT/serieslate.sh.log" '^   serieslate: late: 0 wrong' 1 "serieslate"
}

suite_serieseight() {
  step "serieseight: directed cases (parts A, A2, B, C1, C2 and n8), un-narrowed: the lines against the ones that I read"
  build serieseight
  build seriesn8
  PGPORT=5492 tests/pg.sh tests/serieseight.sh "$OUT/serieseight/serieseight" "$OUT/seriesn8/seriesn8" > "$OUT/serieseight.sh.log" 2>&1 || { cat "$OUT/serieseight.sh.log" | head -40; fail "tests/serieseight"; }
  grep "^   series" "$OUT/serieseight.sh.log"
  need "$OUT/serieseight.sh.log" 'all as expected' 2 "serieseight (e8 and n8)"
}

suite_seriesbuf() {
  step "seriesbuf: endResult() does not wait for a statement behind the result when the end of the result is in the buffer; a time limit that would run out in such a wait loses nothing"
  build seriesbuf
  PGPORT=5493 tests/pg.sh tests/seriesbuf.sh "$OUT/seriesbuf/seriesbuf" > "$OUT/seriesbuf.sh.log" 2>&1 || { cat "$OUT/seriesbuf.sh.log" | head -40; fail "tests/seriesbuf"; }
  grep "^   seriesbuf" "$OUT/seriesbuf.sh.log"
  need "$OUT/seriesbuf.sh.log" '^   seriesbuf: buf: 0 wrong' 1 "seriesbuf"
}

suite_seriesnine() {
  step "seriesnine: what a series still owes is said by every call that starts something, the reason of a getter is kept, dropping a result does not wait for the next statement )"
  build seriesnine
  PGPORT=5494 tests/pg.sh tests/seriesnine.sh "$OUT/seriesnine/seriesnine" > "$OUT/seriesnine.sh.log" 2>&1 || { cat "$OUT/seriesnine.sh.log" | head -40; fail "tests/seriesnine"; }
  grep "^   seriesnine" "$OUT/seriesnine.sh.log"
  need "$OUT/seriesnine.sh.log" '^   seriesnine: 30 cases, 0 wrong' 1 "seriesnine"
}

suite_serieswall() {
  step "serieswall: serieswk on a copy of the package with the wall at 20,000,000 turns: a loop that spins without progress is SLOW on a quiet machine"
  local rounds=100 seeds="1"
  [[ $full == 1 ]] && { rounds=300; seeds="1 5 6 7 9"; }
  bash tests/serieswall.sh $rounds $seeds > "$OUT/serieswall.sh.log" 2>&1 || { cat "$OUT/serieswall.sh.log" | head -40; fail "tests/serieswall"; }
  grep "^   serieswall" "$OUT/serieswall.sh.log" | tail -1
  need "$OUT/serieswall.sh.log" '^   serieswall: .* no loop spins' 1 "serieswall"
}

suite_seriesf1() {
  step "seriesf1: un-narrowed: a pipeline or batch whose large rest waits, the session ends (a FATAL, a COPY the client refuses), every exit: none takes 1 s (the run with the raised wall is serieswall)"
  build seriesf1
  PGPORT=5496 tests/pg.sh tests/seriesf1.sh "$OUT/seriesf1/seriesf1" > "$OUT/seriesf1.sh.log" 2>&1 || { cat "$OUT/seriesf1.sh.log" | head -40; fail "tests/seriesf1"; }
  grep "^   seriesf1" "$OUT/seriesf1.sh.log"
  need "$OUT/seriesf1.sh.log" 'seriesf1: 35 cases, 0 calls of 1 s or more' 1 "seriesf1"
}

suite_serieslow() {
  step "serieslow: an ErrorResponse read without its ReadyForQuery, then the end of the session (a FATAL of its own): the loss belongs to the next statement"
  build serieslow
  PGPORT=5495 tests/pg.sh tests/serieslow.sh "$OUT/serieslow/serieslow" > "$OUT/serieslow.sh.log" 2>&1 || { cat "$OUT/serieslow.sh.log" | head -40; fail "tests/serieslow"; }
  grep "^   serieslow" "$OUT/serieslow.sh.log"
  need "$OUT/serieslow.sh.log" 'serieslow: 8 cases, as expected' 1 "serieslow"
}

suite_seriesw1() {
  step "seriesw1: the ways into a loop on the phase LOSS (a COPY, a row longer than maxMessage, a client_encoding, a FATAL) with a large rest behind, every exit: none takes 1 s"
  build seriesw1
  PGPORT=5498 tests/pg.sh tests/seriesw1.sh "$OUT/seriesw1/seriesw1" > "$OUT/seriesw1.sh.log" 2>&1 || { cat "$OUT/seriesw1.sh.log" | head -40; fail "tests/seriesw1"; }
  grep "^   seriesw1" "$OUT/seriesw1.sh.log"
  need "$OUT/seriesw1.sh.log" 'seriesw1: 40 cases, 0 calls of 1 s or more' 1 "seriesw1"
}

suite_seriespieces() {
  step "seriespieces: a batch and a pipeline of 128 and of 1,000 statements through a proxy with 5 ms of delay: the Flush messages and the turns counted (a new piece only when it is worth a send, and a window that a real network can use)"
  build seriespieces
  PGPORT=5510 tests/pg.sh tests/seriespieces.sh "$OUT/seriespieces/seriespieces" > "$OUT/seriespieces.sh.log" 2>&1 || { cat "$OUT/seriespieces.sh.log" | head -40; fail "tests/seriespieces"; }
  grep "^   seriespieces" "$OUT/seriespieces.sh.log" | tail -8
  need "$OUT/seriespieces.sh.log" 'seriespieces: 4 connections counted; all within bounds' 1 "seriespieces"
}

# The suites that cut, kill and walk, repeated with the window of 56 statements that they were written for (tests/seriessmall.sh); each in the lane of the suites it repeats.
smallsuite() { # GROUP WHAT
  local g=$1 what=$2
  step "small$g: $what, with QUEUE = 64 (a window of 56 statements) in a copy of the package, and the sizes that the large window made larger given back"
  local arg=""
  [[ $full == 1 ]] && arg=full
  bash tests/seriessmall.sh $g $arg > "$OUT/small$g.sh.log" 2>&1 || { cat "$OUT/small$g.sh.log" | head -60; fail "tests/seriessmall $g"; }
  grep "^   seriessmall" "$OUT/small$g.sh.log" | tail -${SMALL_SHOW:-12}
  need "$OUT/small$g.sh.log" "seriessmall $g: window of 56 statements: all green" 1 "small$g"
}
suite_smallkill() { smallsuite kill "serieskill (kind 7: the batch of 60 in two pieces, counted at the proxy) and seriestx (a batch led out after its first pieces)"; }
suite_smallmodel() { smallsuite model "seriesmodel (series of up to 90 statements), seriesrq and seriesrest (a rest that waits behind a piece)"; }
suite_smallkept() { smallsuite kept "serieskept (the cases over the window)"; }
suite_smallk2() { smallsuite k2 "seriesk2 (1 to 166 statements)"; }
suite_smallwk() { smallsuite wk "serieswk (random walks, every mode) and seriesdc (a failure with a window of statements behind it)"; }

suite_seriesfail() {
  step "seriesfail: a pipeline of 20,000 statements that all fail against 20,000 that all work: the CPU of the client, as a ratio (a failure must not walk the statements that are out)"
  build seriesfail
  PGPORT=5511 tests/pg.sh tests/seriesfail.sh "$OUT/seriesfail/seriesfail" > "$OUT/seriesfail.sh.log" 2>&1 || { cat "$OUT/seriesfail.sh.log" | head -40; fail "tests/seriesfail"; }
  grep "^   seriesfail" "$OUT/seriesfail.sh.log"
  need "$OUT/seriesfail.sh.log" 'seriesfail: client CPU of 20,000 statements: .* the failures cost [0-9.]+ times' 1 "seriesfail"
  need "$OUT/seriesfail.sh.log" 'seriesfail: fail: 20000 results, 0 failed' 1 "seriesfail (the working pipeline)"
  need "$OUT/seriesfail.sh.log" 'seriesfail: fail: 20000 results, 20000 failed' 1 "seriesfail (the failing pipeline)"
}

suite_seriesmem() {
  step "seriesmem: 100,000 statements in one batch on a heap of 8 MiB"
  build seriesmem
  PGPORT=5449 tests/pg.sh tests/seriesmem.sh "$OUT/seriesmem/seriesmem" > "$OUT/seriesmem.log" 2>&1 || { cat "$OUT/seriesmem.log" | head -60; fail "tests/seriesmem"; }
  grep "^   seriesmem" "$OUT/seriesmem.log"
  need "$OUT/seriesmem.log" '^   seriesmem: 1 checks, 0 wrong' 1 "seriesmem"
  need "$OUT/seriesmem.log" '^   seriesmem held way [0-4]: 12 checks, 0 wrong' 5 "seriesmem held (no connection keeps what a large statement needed, after any way out of the series)"
}

suite_seriesx() {
  step "seriesx: sizes up to 100,000, large answers and parameters, a program that stops reading, a failing batch of many pieces, a silent server"
  build seriesx
  PGPORT=5442 tests/pg.sh tests/seriesx.sh "$OUT/seriesx/seriesx" > "$OUT/seriesx.log" 2>&1 || { cat "$OUT/seriesx.log" | head -60; fail "tests/seriesx"; }
  grep "^   seriesx" "$OUT/seriesx.log"
  need "$OUT/seriesx.log" '^   seriesx [a-z0-9 -]+: [0-9]+ checks, 0 wrong' 20 "seriesx"
}

suite_serieskill() {
  step "serieskill: mayHaveRun of batch, pipeline and script against the table (cut after every byte, both ways, the server killed)"
  build serieskill
  PGPORT=5448 CUT_PORT=6120 tests/pg.sh tests/serieskill.sh "$OUT/serieskill/serieskill" > "$OUT/serieskill.log" 2>&1 || { cat "$OUT/serieskill.log" | head -60; fail "tests/serieskill"; }
  grep "^   serieskill" "$OUT/serieskill.log"
  local skn='[0-9]{2,}' skc='[0-9]{4}'
  [[ -z ${SK_ONLY:-} ]] || { skn='[0-9]+'; skc='[0-9]{2,}'; }
  need "$OUT/serieskill.log" "^   serieskill (c2s|s2c|kill): $skn cases, [1-9][0-9]* lost, .* 0 wrong;" 3 "serieskill"
  need "$OUT/serieskill.log" "^   serieskill c2s: $skc cases" 1 "serieskill c2s"
  need "$OUT/serieskill.log" '^   serieskill small (c2s|s2c) \(kinds [0-9]+, from [0-9]+ to [0-9]+\): [0-9]{2,} cases, .* 0 wrong;' $([[ -n ${SK_SKIP_SMALL:-} ]] && echo 0 || echo 5) "serieskill small"
  need "$OUT/serieskill.log" '^   serieskill pieces: the batch of 60 had [0-9]+ Flush messages, wanted [01] ' 1 "serieskill pieces"
  need "$OUT/serieskill.log" '^   serieskill (c2s|s2c) \(later pieces, from [0-9]+ to [0-9]+\): [0-9]{3,} cases, .* 0 wrong;' 2 "serieskill later pieces"
}

suite_seriestx() {
  step "seriestx: a series and the transaction around it: every way out of a block, and the cases of the end of a block"
  build seriestx
  PGPORT=5444 tests/pg.sh tests/seriestx.sh "$OUT/seriestx/seriestx" > "$OUT/seriestx.log" 2>&1 || { cat "$OUT/seriestx.log" | head -60; fail "tests/seriestx"; }
  grep "^   seriestx" "$OUT/seriestx.log"
  need "$OUT/seriestx.log" '^   seriestx (ways: 48|rulings: 8) checks, 0 wrong' $(echo ${TX_MODES:-ways rulings} | wc -w) "seriestx"
}

suite_seriesrev() {
  step "seriesrev: programs of the series suites (sr: a series and transaction(), sizes of unread answers; ct: cuts inside transactions)"
  build seriessr & build seriesct & wait
  PGPORT=5445 tests/pg.sh tests/seriessr.sh "$OUT/seriessr/seriessr" > "$OUT/seriessr.log" 2>&1 || { cat "$OUT/seriessr.log" | head -60; fail "tests/seriessr"; }
  grep "^   seriessr" "$OUT/seriessr.log"
  PGPORT=5446 tests/pg.sh tests/seriesct.sh "$OUT/seriesct/seriesct" > "$OUT/seriesct.log" 2>&1 || { cat "$OUT/seriesct.log" | head -60; fail "tests/seriesct"; }
  grep "^   seriesct" "$OUT/seriesct.log"
  need "$OUT/seriessr.log" '^   seriessr: 28 checks, 0 wrong' 1 "seriessr"
  need "$OUT/seriesct.log" '^   seriesct kind [0-3]: 149 cuts, [1-9][0-9]* lost, .*wrong 0, place wrong 0' 4 "seriesct"
}

suite_seriesrq() {
  step "seriesrq: a long first answer while 59 requests of 30 KB (hold) or 2,000 of 4 KB (the others) go out (count, hold, burst, mute)"
  build seriesrq
  tests/seriesrq.sh "$OUT/seriesrq/seriesrq" > "$OUT/seriesrq.log" 2>&1 || { cat "$OUT/seriesrq.log" | head -60; fail "tests/seriesrq"; }
  grep "^   seriesrq" "$OUT/seriesrq.log"
  need "$OUT/seriesrq.log" '^   seriesrq (count|hold|burst|mute) batch [01]: ' 10 "seriesrq"
  need "$OUT/seriesrq.log" '^   seriesrq hold batch [01]: 20 of 20 runs ended well' 4 "seriesrq hold"
}

suite_seriescache() {
  step "seriescache: the statement cache inside a series, judged by the messages sent (a scripted server prints them)"
  build seriescache
  tests/seriescache.sh "$OUT/seriescache/seriescache" > "$OUT/seriescache.log" 2>&1 || { cat "$OUT/seriescache.log" | head -60; fail "tests/seriescache"; }
  grep "^   seriescache" "$OUT/seriescache.log"
  need "$OUT/seriescache.log" '^   seriescache: 8 sections, 0 wrong' 1 "seriescache"
}

suite_seriesend() {
  step "seriesend: how a series ends (rollback() and the end of transaction(), finish() and unseen failures, timeoutOnce())"
  build seriesend
  PGPORT=5455 tests/pg.sh tests/seriesend.sh "$OUT/seriesend/seriesend" > "$OUT/seriesend.log" 2>&1 || { cat "$OUT/seriesend.log" | head -60; fail "tests/seriesend"; }
  grep "^   seriesend" "$OUT/seriesend.log"
  need "$OUT/seriesend.log" '^   seriesend: 24 checks, 0 wrong' 1 "seriesend"
}

suite_seriesst() {
  step "seriesst: a refused start after a good series, chains as text, prepared transactions behind comments, single calls after a led-out series)"
  build seriesst
  PGPORT=5457 tests/pg.sh tests/seriesst.sh "$OUT/seriesst/seriesst" > "$OUT/seriesst.log" 2>&1 || { cat "$OUT/seriesst.log" | head -60; fail "tests/seriesst"; }
  grep "^   seriesst" "$OUT/seriesst.log"
  need "$OUT/seriesst.log" '^   seriesst: 63 checks, 0 wrong' 1 "seriesst"
}

suite_seriesclaim() {
  step "seriesclaim: which series nextResult(), endResult() and finish() speak for (Busy, a refused start, any other call, twice)"
  build seriesclaim
  PGPORT=5458 tests/pg.sh tests/seriesclaim.sh "$OUT/seriesclaim/seriesclaim" > "$OUT/seriesclaim.log" 2>&1 || { cat "$OUT/seriesclaim.log" | head -60; fail "tests/seriesclaim"; }
  grep "^   seriesclaim" "$OUT/seriesclaim.log"
  need "$OUT/seriesclaim.log" '^   seriesclaim: 54 checks, 0 wrong' 1 "seriesclaim"
}

suite_seriesrest() {
  step "seriesrest: a series with a rest of a piece waiting (the time limit, a kill, skip(), finish(), rollback() and the end of transaction() while it waits)"
  build seriesrest
  PGPORT=5459 tests/pg.sh tests/seriesrest.sh "$OUT/seriesrest/seriesrest" > "$OUT/seriesrest.log" 2>&1 || { cat "$OUT/seriesrest.log" | head -60; fail "tests/seriesrest"; }
  grep "^   seriesrest" "$OUT/seriesrest.log"
  need "$OUT/seriesrest.log" '^   seriesrest ok (limit|kill|skip|finish|rollback|endtx) kind [12]: ' 12 "seriesrest"
}

suite_seriesuse() {
  step "seriesuse: what a refused call uses up: timeoutOnce() and uncached() are for the next call that starts something, whatever comes of it (11 calls x the reasons x 2 settings)"
  build seriesuse
  PGPORT=5463 tests/pg.sh tests/seriesuse.sh "$OUT/seriesuse/seriesuse" > "$OUT/seriesuse.log" 2>&1 || { cat "$OUT/seriesuse.log" | head -60; fail "tests/seriesuse"; }
  grep "^   seriesuse" "$OUT/seriesuse.log"
  need "$OUT/seriesuse.log" '^   seriesuse: 78 checks, 0 wrong' 1 "seriesuse"
}

suite_seriescnt2() {
  step "seriescnt2: a pipeline [BEGIN nonsense, INSERT, INSERT] cut after each byte"
  build seriescnt2
  PGPORT=5464 tests/pg.sh tests/seriescnt2.sh "$OUT/seriescnt2/seriescnt2" > "$OUT/seriescnt2.log" 2>&1 || { cat "$OUT/seriescnt2.log" | head -60; fail "tests/seriescnt2"; }
  grep "^   seriescnt2" "$OUT/seriescnt2.log"
  need "$OUT/seriescnt2.log" '^   seriescnt2 [cs] kind 2: [0-9]+ cuts, [1-9][0-9]* lost, [0-9]+ true, HIDDEN 0, TRUE 0' 2 "seriescnt2"
}

suite_serieskept() {
  step "serieskept: mayHaveRun by enumeration (every series of length 1 to 3 of eleven statements, three kinds, four contexts, six ways out, cuts behind each whole message), the oracle a second connection"
  build serieskept
  # --full takes every series of length 3, the default every 11th
  SK_ALL=$full PGPORT=5465 tests/pg.sh tests/serieskept.sh "$OUT/serieskept/serieskept" > "$OUT/serieskept.log" 2>&1 || { cat "$OUT/serieskept.log" | head -60; fail "tests/serieskept"; }
  grep "^   serieskept" "$OUT/serieskept.log"
  need "$OUT/serieskept.log" '^   serieskept (run|cut) kind [123]: [0-9]+ cases, HIDDEN 0, MISSING 0, needless [0-9]+ \(exact region 0\)' 6 "serieskept"
}

suite_seriesclose() {
  step "seriesclose: after a message that was cut no byte may follow (cx): close(), the time limit, rollback(), the end of transaction(), a single flight"
  build seriesclose
  PGPORT=5466 tests/seriesclose.sh "$OUT/seriesclose/seriesclose" > "$OUT/seriesclose.log" 2>&1 || { cat "$OUT/seriesclose.log" | head -60; fail "tests/seriesclose"; }
  grep "^   seriesclose" "$OUT/seriesclose.log" | tail -24
  need "$OUT/seriesclose.log" '^   seriesclose: [0-9]+ cases, 0 wrong' 1 "seriesclose"
}

suite_serieshg() {
  step "serieshg: a statement fails while the rest of a piece waits (as a matrix: position, size, kind, way out, loopback and slow socket)"
  build serieshg
  PGPORT=5467 tests/pg.sh tests/serieshg.sh "$OUT/serieshg/serieshg" > "$OUT/serieshg.log" 2>&1 || { cat "$OUT/serieshg.log" | head -60; fail "tests/serieshg"; }
  grep "^   serieshg" "$OUT/serieshg.log"
  need "$OUT/serieshg.log" '^   serieshg (loopback|slow) size [0-9]+ kind [12]: 28 cases, 0 wrong' 14 "serieshg"
}

suite_seriesnet() {
  step "seriesnet: a series over a socket that looks like a real network (segment size 536, a receive buffer of 4096): sends block, and the answers must be read meanwhile"
  build seriesrq
  tests/seriesnet.sh "$OUT/seriesrq/seriesrq" > "$OUT/seriesnet.log" 2>&1 || { cat "$OUT/seriesnet.log" | head -60; fail "tests/seriesnet"; }
  grep "^   seriesnet" "$OUT/seriesnet.log"
  need "$OUT/seriesnet.log" '^   seriesnet (hold|fatal|quiet|slowread|peak|big) batch [01]( rows [0-9]+)?: ' 14 "seriesnet"
}

suite_seriesrev2() {
  step "seriesrev2: programs of the series suites (a result cut in its rows, places and effects of cuts, single cases, unread rows, the cache in a mix), and seriesrq, seriescache and seriesend"
  build seriescut & build seriesplace & build seriesn3 & build seriesfr & build seriesmx & wait
  PGPORT=5451 tests/pg.sh tests/seriescut.sh "$OUT/seriescut/seriescut" > "$OUT/seriescut.log" 2>&1 || { cat "$OUT/seriescut.log" | head -60; fail "tests/seriescut"; }
  grep "^   seriescut" "$OUT/seriescut.log" | cut -c1-200
  PGPORT=5452 tests/pg.sh tests/seriesplace.sh "$OUT/seriesplace/seriesplace" > "$OUT/seriesplace.log" 2>&1 || { cat "$OUT/seriesplace.log" | head -60; fail "tests/seriesplace"; }
  grep "^   seriesplace" "$OUT/seriesplace.log"
  PGPORT=5453 tests/pg.sh tests/seriesn3.sh "$OUT/seriesn3/seriesn3" > "$OUT/seriesn3.log" 2>&1 || { cat "$OUT/seriesn3.log" | head -60; fail "tests/seriesn3"; }
  grep "^   seriesn3" "$OUT/seriesn3.log"
  PGPORT=5454 tests/pg.sh tests/seriesfr.sh "$OUT/seriesfr/seriesfr" > "$OUT/seriesfr.log" 2>&1 || { cat "$OUT/seriesfr.log" | head -60; fail "tests/seriesfr"; }
  grep "^   seriesfr" "$OUT/seriesfr.log"
  PGPORT=5456 tests/pg.sh tests/seriesmx.sh "$OUT/seriesmx/seriesmx" > "$OUT/seriesmx.log" 2>&1 || { cat "$OUT/seriesmx.log" | head -60; fail "tests/seriesmx"; }
  grep "^   seriesmx" "$OUT/seriesmx.log"
  need "$OUT/seriescut.log" '^   seriescut cut kind [123] cache [01] shape [01]: [0-9]+ cases, [0-9]+ lost, partial [0-9]+, SHORT 0, SILENT 0, FIN 0, CONTROL ok, VACUOUS no' 10 "seriescut cut"
  need "$OUT/seriescut.log" '^   seriescut smallcut kind [123] cache [01] shape [01]: [0-9]+ cases, [0-9]+ lost, partial [0-9]+, SHORT 0, SILENT 0, FIN 0, CONTROL ok, VACUOUS no' 10 "seriescut smallcut"
  need "$OUT/seriescut.log" '^   seriescut slow kind [123] cache [01]: [0-9]+ cases, [0-9]+ lost, partial [0-9]+, SHORT 0, SILENT 0, FIN 0, VACUOUS no' 5 "seriescut slow"
  need "$OUT/seriescut.log" '^   seriescut kill kind [123] cache [01]: ok: ' 5 "seriescut kill"
  need "$OUT/seriesplace.log" '^   seriesplace kind [0-5]: [0-9]+ cuts, [1-9][0-9]* lost, effect wrong 0, place wrong 0, finish wrong 0, finish\(\) says nothing kept though it was 0' 6 "seriesplace"
  need "$OUT/seriesplace.log" '^   seriesplace small kind [0-5]: [0-9]+ cuts, [1-9][0-9]* lost, effect wrong 0, place wrong 0, finish wrong 0, finish\(\) says nothing kept though it was 0' 6 "seriesplace small"
  need "$OUT/seriesn3.log" '^   seriesn3: 20 checks, 0 wrong' 1 "seriesn3"
  need "$OUT/seriesfr.log" '^   seriesfr: 360 cases, 0 wrong' 1 "seriesfr"
  need "$OUT/seriesfr.log" '^   seriesfr small socket: 360 cases, 0 wrong' 1 "seriesfr small"
  need "$OUT/seriesmx.log" '^   seriesmx seed [0-9]+ cache [0-9]+: [0-9]+ calls, [0-9]+ series, [0-9]+ compared, [0-9]+ stale \(0A000, 26000\), hits [1-9][0-9]*, 0 wrong' 6 "seriesmx"
  suite_seriesrq
  suite_seriescache
  suite_seriesend
  suite_seriesnet
  suite_seriesrest
  suite_seriesst
  suite_seriesclaim
  suite_seriesuse
  suite_seriescnt2
}

suite_bytes() {
  step "bytes: the messages sent by 30 mixed calls without any series, dumped for a comparison with another build"
  build bytes
  tests/bytes.sh "$OUT/bytes/bytes" "$OUT" > "$OUT/bytes.log" 2>&1 || { cat "$OUT/bytes.log" | head -20; fail "tests/bytes"; }
  cat "$OUT/bytes.log"
  need "$OUT/bytes.log" '^   bytes \(cache [04]\): [0-9]+ calls ok, [0-9]{3} messages' 2 "bytes"
}

suite_seriesmodel() {
  step "seriesmodel: random batches and pipelines of random statements against a model, the cache off and on, in transaction() too"
  build seriesmodel
  PGPORT=5447 tests/pg.sh tests/seriesmodel.sh "$OUT/seriesmodel/seriesmodel" > "$OUT/seriesmodel.log" 2>&1 || { cat "$OUT/seriesmodel.log" | head -60; fail "tests/seriesmodel"; }
  grep "^   seriesmodel" "$OUT/seriesmodel.log"
  need "$OUT/seriesmodel.log" '^   seriesmodel cache [03] seed [1-5]: 120 series, 0 wrong, kinds picked [1-9][0-9]* [1-9][0-9]* [1-9][0-9]* [1-9][0-9]* [1-9][0-9]* [1-9][0-9]* [1-9][0-9]* [1-9][0-9]* [1-9][0-9]*,' 10 "seriesmodel"
  need "$OUT/seriesmodel.log" '^   seriesmodel cache [03] seed [1-5]: .* probes [1-9][0-9]* \(0 wrong\)' 10 "seriesmodel probes"
  need "$OUT/seriesmodel.log" '^   seriesmodel small socket cache 3 seed 1: 120 series, 0 wrong' 1 "seriesmodel small socket"
  need "$OUT/seriesmodel.log" '^   seriesmodel cache 3 seed [1-5]: .* hits [1-9][0-9]*, uncached [1-9]' 5 "seriesmodel hits"
}

suite_speed() {
  step "speed: batch and pipeline at depths 1, 16 and 128 against libpq in C and against pgbench, in pipeline mode (needs a quiet machine; not in the default lanes)"
  build speed --release
  PGPORT=5450 tests/pg.sh tests/speed.sh "$OUT/speed/speed" > "$OUT/speed.log" 2>&1 || { cat "$OUT/speed.log" | head -80; fail "tests/speed"; }
  grep "^   speed" "$OUT/speed.log" | grep -v " round "
}

suite_cachekill() {
  step "cachekill: mayHaveRun against the table with the statement cache on (statements and whole transactions cut after every byte)"
  BOUT=$OUT/ck
  build kill & build txkill & wait
  PGPORT=5440 CUT_PORT=6110 CPG_CACHE=2 tests/pg.sh tests/kill.sh "$BOUT/kill/kill" > "$OUT/cachekill.log" 2>&1 || { cat "$OUT/cachekill.log" | head -40; fail "tests/kill with the cache"; }
  grep -E "^   (tx)?kill" "$OUT/cachekill.log"
  BOUT=
}

suite_cachetx() {
  step "cachetx: the transaction suite (tx, gh, trand, cancels) with the statement cache on"
  BOUT=$OUT/ct
  build tx & build trand & build gh & wait
  PGPORT=5441 CPG_CACHE=3 tests/pg.sh tests/tx.sh "$BOUT/tx/tx" > "$OUT/cachetx.log" 2>&1 || { cat "$OUT/cachetx.log" | head -60; fail "tests/tx with the cache"; }
  grep "^   tx" "$OUT/cachetx.log"
  BOUT=
}

suite_cachebench() {
  step "cachebench: the time of a lookup by key with and without the cache (paired rounds)"
  build cachebench --release
  PGPORT=5442 tests/pg.sh tests/cachebench.sh "$OUT/cachebench/cachebench" 7 20000 > "$OUT/cachebench.log" 2>&1 || { cat "$OUT/cachebench.log" | tail -12; fail "tests/cachebench"; }
  tail -1 "$OUT/cachebench.log"
}

suite_pooler() {
  step "pooler: the cache and transactions behind a real PgBouncer (pool modes transaction and session, the cache on and off, sessions and the pooler killed)"
  build pooler
  PGPORT=5443 tests/pg.sh tests/pooler.sh "$OUT/pooler/pooler" > "$OUT/pooler.log" 2>&1 || { cat "$OUT/pooler.log" | head -60; fail "tests/pooler"; }
  grep "^   " "$OUT/pooler.log"
  need "$OUT/pooler.log" 'clients x [0-9]+ rounds, [0-9]+ failed calls .*the table agrees with the clients: yes' 17 "pooler (the mix, series and transaction-heavy runs)"
  need "$OUT/pooler.log" '^   (ddl|ddltx|ddlp) through the pooler' 10 "pooler (the DDL runs)"
  need "$OUT/pooler.log" '^   (sessions killed behind port|client side cut behind port) .* [0-9]+ rounds?, .* 0 wrong .*\[exit 0\]' 6 "pooler (sessions killed and the client side cut, with transaction(), exec(), batch, pipeline, script and a large statement)"
}

suite_many() {
  step "many: 100,000 queries on a heap of 8 MiB"
  build many
  PGPORT=5433 tests/pg.sh "$OUT/many/many" > "$OUT/many.log" 2>&1 || { cat "$OUT/many.log"; fail "tests/many"; }
  echo "   $(tail -1 "$OUT/many.log")"
}

suite_faults() {
  step "faults: the scripted server"
  build fake & build faults & wait
  [[ -x $OUT/fake/fake && -x $OUT/faults/faults ]] || fail "the fault programs did not build"
  tests/faults.sh "$OUT/fake/fake" "$OUT/faults/faults" > "$OUT/faults.log" 2>&1 \
    || { grep -v '^ok ' "$OUT/faults.log" | head -60; fail "the faults suite"; }
  grep -E '^(ok|==)' "$OUT/faults.log" | grep -c '^== .*: ok' | sed 's/^/   modes ok: /'
  grep -E '^checks|^[0-9]+ checks' "$OUT/faults.log" | awk '{ n += $1 } END { print "   " n " checks" }'
}

suite_model() {
  step "model: random calls against a model of the state table and the data"
  build model
  PGPORT=5435 tests/pg.sh bash -c "source tests/limit.sh; for s in 1 2 3 4; do tmo 130 \"$OUT/model/model\" \$s 8000 || exit 1; done" > "$OUT/model.log" 2>&1 \
    || { grep -v "^seed" "$OUT/model.log" | head -20; fail "tests/model"; }
  echo "   $(grep -c '^seed' "$OUT/model.log") seeds, $(sed -n 's/^seed [0-9]*: \([0-9]*\) rows checked.*/\1/p' "$OUT/model.log" | awk '{ s += $1 } END { print s }') rows compared, 0 wrong"
}

suite_kill() {
  step "kill: mayHaveRun against the table, with the connection cut or the session killed"
  build kill & build txkill & wait
  PGPORT=5436 tests/pg.sh tests/kill.sh "$OUT/kill/kill" > "$OUT/kill.log" 2>&1 || { cat "$OUT/kill.log" | head -40; fail "tests/kill"; }
  grep -E "^   (tx)?kill" "$OUT/kill.log"
}

suite_bench() {
  step "bench: client CPU for 5 million rows"
  build bench --release
  build bench2 --release
  PGPORT=5434 tests/pg.sh tests/bench.sh "$OUT/bench/bench" "$OUT/bench2/bench2" 1000000 5 13 > "$OUT/bench.log" 2>&1 \
    || { cat "$OUT/bench.log"; fail "tests/bench"; }
  grep -E "^(load|paired|information|ratio|[a-z-]+: median)" "$OUT/bench.log"
  local c x
  c=$(tail -1 "$OUT/bench.log" | sed -E 's/^ratio: cursor ([0-9.]+) .*/\1/')
  x=$(tail -1 "$OUT/bench.log" | sed -E 's/.*with text ([0-9.]+) .*/\1/')
  awk -v c="$c" -v x="$x" 'BEGIN { exit !(c > 0 && c <= 1.15 && x > 0 && x <= 2.1) }' \
    || fail "the client's CPU is over its limit: cursor $c times the hand-written loop with a deadline (1.15), with a text $x times the old loop (2.1)"
}

run_suite() {
  case $1 in
    obligations | secrets | gate | parts | refused | live | tx | cache | series | seriesx | serieskill | seriestx | seriesrev | seriesrev2 | seriesrq | seriesnet | serieskept | seriesclose | serieshg | seriesuse | seriescnt2 | seriesrest | seriesst | seriesclaim | seriescache | seriesend | seriesmodel | seriesmem | seriesdc | seriesexits | serieswk | seriesd2 | seriesfp | serieshp | seriess1 | seriesrf | seriesrb | seriesal | seriesidle | seriesidlew | serieslate | serieseight | seriesbuf | seriesnine | serieswall | seriesf1 | serieslow | seriesw1 | seriespieces | seriesfail | smallkill | smallmodel | smallkept | smallk2 | smallwk | seriesen | seriesnn | seriessw | seriesbf | seriesk2 | seriesmc | seriesnu | serieskp | seriespb | speed | bytes | cachekill | cachetx | cachebench | pooler | getters | model | kill | rows | many | faults | bench) "suite_$1" ;;
    *) fail "no suite $1" ;;
  esac
}

# Lanes side by side. Each lane is a subshell with its output in a file of its own and its exit code kept: a lane that
# fails turns the run red, and its log is shown. Nothing a lane prints is lost or mixed with another's.
if [[ ${#lanes[@]} -gt 0 ]]; then
  pids=()
  i=0
  for l in "${lanes[@]}"; do
    i=$((i + 1))
    ( for s in $l; do run_suite "$s"; done ) > "$OUT/lane.$i.log" 2>&1 &
    pids+=($!)
  done
  red=0
  i=0
  for p in "${pids[@]}"; do
    i=$((i + 1))
    st=0
    wait "$p" || st=$?
    echo "== lane $i (${lanes[$((i - 1))]}): exit $st"
    cat "$OUT/lane.$i.log"
    [[ $st == 0 ]] || red=1
  done
  [[ $red == 0 ]] || fail "a lane failed"
fi
for s in "${suites[@]}"; do run_suite "$s"; done
echo "== ok"
