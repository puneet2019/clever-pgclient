#!/usr/bin/env bash
# The gate: everything that must hold before a commit (README.md, "Build and verify").
#
#   tests/run.sh [--full] [--suite NAME]... [--lane "NAME NAME.."]...
#
# Suites (they do not depend on each other, so they can run side by side, each in a call of its
# own; none given: all of them but bench; --full adds bench and samples more):
#   obligations  `clever check` and `clever fmt --check` of every source and test program;
#                `clever prove` of src/laws.clvr (each law proven, or listed in
#                tests/tested_laws.txt and passing `clever test`; the list names no other law;
#                tests/prover.sh: a prover that dies or reports too little is a failure);
#                `clever laws --vacuity`, its log decided by tools/vacuity.sh; no `unsafe`, no
#                export, no @noabort in src/
#   secrets      `clever secrets` of every file; the password and the SCRAM keys appear in
#                src/login.clvr only, and nothing declassifies in src/; `clever lock` of
#                tests/unit (the trust surface of the public API) is current
#   gate         `clever gate src/api.clvr`: the declassify sites, clever-sasl's and clever-kdf's
#                included, are exactly tests/declassify.expect; no unsafe, sorry or axiom; the laws not
#                proven there are exactly those of tests/gate.expect (tests/gate.sh judges the whole
#                report), and tests/gate/ord.clvr has the proofs its budget leaves out (about 2
#                minutes: the gate proves the dependencies' laws again)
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
#   nullpar      the NULL of a parameter goes as its value goes: every parameter function over neighbouring column types, five ways, the types on the wire; a float for an integer place is refused
#   typespar     a timestamp, a timestamptz or a list of text, sent as text with its type left open, is checked against the type the server describes for its place: each case as a single call,
#                a hit, in a block, a batch and a pipeline, in a zone that is not UTC, the table looked at; the rule of the built-in array types against pg_type
#   typesuuid    the uuid as a value (PgUuid): the server as the oracle both ways, NULL, every other getter, every way a row is read, widths 0 to 20 and NULL against a scripted server
#   typesarr     lists of one dimension (int8Array, textArray, uuidArray and OrNull; the parameters): the server as the oracle both ways, NULL, quoting, 100,000 ids, the cache, malformed values
#   lists        list(), inside(), dims(): the server as the oracle for every type with a getter, 1 to 6 dimensions, lower bounds, records, types of the database, each shape refused by its name; hostile values,
#                each judged by the server too; listplants: each rule broken once (tests/listplants.txt), each red
#   typestime    date, timestamp, timestamptz and DateTime both ways: the server as the oracle for the numbers, four TimeZone and DateStyle settings, every day of a window (--full: of the whole range)
#   typeslearn   learnTypes(): the catalogue read once; text() and the list getters for an enum, citext, a domain over text; a list refused for a learned scalar place; the failure texts by what a type is over; a schema in front of pg_catalog with types, operators and a pg_notify() of its own
#   typesti      time and interval as values (PgTime, PgInterval): the server as the oracle both ways in a New York session and each IntervalStyle, the places, the edges, the infinities, a scripted server
#   susp         the suspended calls of one connection, built by default and with --via-c: a call ends when the server answers (not at its time limit), a limit strikes, a cancel by the handle of
#                another task (and its last receive, ordered by events, on one thread: tests/hold), a notification, 16 MiB sent, 16 tasks with a connection each
#   closeonce    a socket is closed once, whichever copy of the connection closes it: by default and with --via-c, blocking and suspended, each with other connections opened at that moment; red without the repair
#   settings     what a cached text keeps when a setting, the search_path or a temporary table changes: on one connection, and between two clients of PgBouncer (README, "The statement cache, and poolers")
#   twins        the suspended twins of the waiting calls are what tools/twins.pl derives (derived again, formatted, equal to src/), and the tool stops at an unknown receiver, a blocking
#                primitive, a missing hand-written twin and a twin that would reach a call that has none
#   listsend     list(), listOrNull(), listFrom(): the eight types there and back with the server as the oracle, 1 to 6 dimensions, first indexes, empty and NULL lists in statements that need the type, each way to send, every
#                refusal by its words with nothing sent; listparts: the inner form of a value with parts, against the server
#   listask      lists whose type the client asks for: every sort of element into every type of list, there and back by random lists, batches, pipelines, transactions, the cache, a table that an earlier statement of the
#                same batch changes, a pool that learns the types, and through PgBouncer in transaction mode with fewer connections than clients
#   listgate     the time between that question and the statement, held open by a proxy (tests/listgate/gate.pl): the limits of both sides, an ALTER, a cancel before, in between and too late, the connection cut at every
#                byte, 19 answers that lie; the messages of each call are compared with a file; askplants: each rule of both broken once (tests/askplants.txt)
#   ranges       ranges and multiranges, read, sent and in typed rows of COPY: 19 types with every pair of bounds, the server's lower(), upper() .. and text as the oracle; every sort of bound into every type of range; each refusal
#                by its words, and what it names works; a place that changes its type earlier in the batch, between the question and the statement, and behind PgBouncer; rangeplants: each rule broken once (tests/rangeplants.txt)
#   composites   composite types of the database, read: every sort of field against the same value in a record, random types of any depth against to_jsonb(), nested in lists, domains and ranges, types that change while a connection
#                knows them, a constant in a kept statement, each refusal by its words, what is not sent yet and the text way for it; directly and behind PgBouncer; compplants: each rule broken once (tests/compplants.txt)
#   compsend     composite types as parameters: fields of every sort against the server's own view of the stored value, lists and ranges of them, domains, each way to send, each refusal by its words with nothing sent,
#                types that another session changes, a procedure that commits, a pool; directly and behind PgBouncer; compsendplants: each rule broken once (tests/compsendplants.txt)
#   copycomp     composites in the rows of copyRows(): every sort of field, lists, ranges, domains and composites of them against the same values as parameters, each refusal by its words with nothing stored, types that
#                another session changes before, between and behind the rows, a view, a pool, a server without currtid2(), a session that ends behind a refusal, the messages on the wire; directly and behind PgBouncer; copycompplants: each rule broken once
#                (tests/copycompplants.txt, also those of int4() and int8() for int2 and oid inside a value)
#   compgate     the same type altered by another session between any two messages of the client (the proxy tests/compgate/gate.pl), for each way to send: stored is the right value or nothing, and what the error says of it
#                is true; the messages of each call are compared with a file (tests/compgate/wire.expect)
#   exchange     another server behind PgBouncer, in which the same oids are types of other kinds: 14 kinds against 15, six ways to send, kept and new statements; what a check of the learned types counts for, passed and failed; a
#                server that changes at every flight; a pool; stored is the right value or nothing (tests/exchange.sh); exchangeplants1, exchangeplants2: each rule of the check broken once (tests/exchangeplants.txt)
#   castloss     every cast that the text of a refusal names, against every column type that takes its result (pg_cast): awkward values stored and compared, one value and a list, a column and a domain; what is
#                lost must be told by the text, and the table must be the one that was read (tests/castloss/expected.txt)
#   book         the pool's book (src/book.clvr), which needs no server: the laws of src/booklaws.clvr proven and none vacuous, a lock inside a lock refused, single steps with their exact
#                answers, `clever sim` over 28 ways to run seven tasks and a shut() (--full: three times the schedules), random worlds against a model in Perl, real threads; bookplants1, bookplants2: a plant for each rule (tests/book/plants.txt), each red
#   pool         the pool against PostgreSQL 17 and a scripted server (tests/pool.sh): what a user leaves behind, what the server fixed when it parsed his statements, behind PgBouncer, whose connection it is, every answer to a reset, the line without handles, a cancel of
#                the last user, 1,000 takes with failures, the memory, the cost of the suspended form; blocking and suspended; poolblocks (blocks, crowds, crashes, memory), poolage (ages, the question, tend(), shut(), passwords, a silent proxy) and
#                poolplants1 to 3 (a plant for each rule, tests/pool/plants.txt, each red) are its other parts
#   copycut      COPY FROM STDIN: the connection cut after every byte, the session ended behind every message and while the commit waits: mayHaveRun against the rows
#   copycalls, copyfake, copymem   each line of the table of DESIGN "COPY" against PostgreSQL; a scripted server that judges the client; 400 MB on a heap of 4 MiB, one row of 200 MB
#   copyout      a file or a program given to copyFrom() by mistake: mayHaveRun against exec() and the file on the server
#   copyto       COPY TO STDOUT: each line of its table in DESIGN; four formats against the file that the server writes; a cancel that is late, lost, dropped or not possible
#   copyrows     typed rows (copyRows): random rows of 33 columns against INSERT with params() and with literals; every function of the row against every type of column; the rules one by one
#   copylists    lists in typed rows: random lists of 31 types of elements against COPY as text and INSERT, directly and through PgBouncer; every function in the block of a list against 29 types; the rules one by one
#   copyrules    their rules: a value that is refused at any place among random rows, compared with the table; rows, copies of rows and of the connection used twice; the limits
#   poolcopy     COPYs of a pool, directly and behind PgBouncer: what a user leaves open, and 16 tasks whose every COPY is compared with the rows; copyplants1 to 3: each rule of COPY broken once (tests/copyplants.txt), each red
#   copyask      what copyRows() asks before its COPY: tables, views and roles against copyFrom(); a table exchanged while the COPY waits; text types with an input function of their own
#   loopend      a loop over next() that ended before the end of the data is never followed by ok() true: copyTo() and query(), alone, from the cache and in a transaction, 17 ways to end
#   copytx       COPY behind PgBouncer in transaction mode and outside a transaction: twelve clients on three connections of the server, each COPY compared with the rows (PgBouncer 1.26.2 or later)
#   restlist     what becomes of every field of a connection in a pool is decided (tools/rest.list)
#   onelean      tools/onelean.pl, which lets one Lean run at a time: two do not overlap, a killed one lets the next go on, arguments and exit code come through; seven plants
#   scrub        what a login leaves in memory (Linux, /proc): the keys of the SCRAM exchange and the password forms in the dead stack and in the other writable memory, default and release
#                build, and the plant (--release --no-zeroize-secrets) that must show them; refused where /proc cannot be read
#   typesnum     numeric as a value (PgNumeric): the server as the oracle both ways, units() and pgNumeric(), every malformed form against the scripted server
#   a-NAME       the suite NAME with its test programs made suspended (ASYNC=1, tools/twins.pl --program): the lanes ASYNC_LANES, run after the others by --full and alone by --async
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
# No option: the short run. Five lanes run side by side (the first: obligations, secrets, onelean, cachekill, pooler, series, seriesx, serieskill, seriestx ..; see the list `lanes` below:
# suites without tight time bounds, each with its own server on its own port and data directory, its own build
# directory and its own log), then live, tx, rows, faults and cachebench one after the other (rows and faults have time bounds, live
# and tx time cases). --full adds, at the end and each alone, `gate` (it proves the dependencies' laws again: 3 minutes, 3.7 GB) and
# bench, which needs the machine to itself. `--lane "a b"` (repeated) runs those lanes side by side and nothing else:
# a lane that fails turns the run red, whatever the other does (its log is in out/test/lane.N.log).
#
# Heavy steps take the host lock (tools/heavy.sh). CLEVER_TV=strict: a function the translation
# validator rejects is an error. Needs initdb, postgres and psql on PATH, and taskset for bench.
# Programs that handle secrets (the login) are built with the default codegen units: CleverLang 0.4.2 failed to build such an
# executable unless it was given --cgu 1 ("use of undefined value '@clv.stack.scrub'"), 0.4.3 does not. Expected values never come from the code under test: they are the
# documentation's, the SQL's and the scripted server's own bytes.
set -euo pipefail
export CLEVER_ENGINE=${CLEVER_ENGINE:-lean}
cd "$(dirname "$0")/.."
export CLEVER_TV=strict
C=tools/clever.sh
OUT=out/test
[[ ${ASYNC:-0} == 1 ]] && OUT=out/async
mkdir -p "$OUT"
# a generated *.proofs.json in src/ makes `clever test` skip the laws it lists: it must not be there
if ls src/*.proofs.json > /dev/null 2>&1; then echo "FAIL: src/ holds a generated proofs file ($(ls src/*.proofs.json | tr '\n' ' ')): remove it"; exit 1; fi
# the logs of a red suite are kept (out/red/DATE.PID): the next run writes over out/test, and the clients of a failure that happens now and then must still be there to be read
keeplogs() {
  local d
  d="out/red/$(date +%m%d-%H%M%S).$$"
  mkdir -p "$d" 2> /dev/null || return 0
  find "$OUT" -maxdepth 2 -type f \( -name '*.log' -o -name '*.srv' -o -name '*.out' -o -name '*.diff' -o -name '*.lines' -o -name '*.cpu' \) -size -4M -exec cp {} "$d"/ \; 2> /dev/null
  echo "   the logs of this red run are kept in $d"
}
# a red suite shows the first lines of its log AND every line of it that says WRONG or FAIL (a suite with many lines can have its reason behind the first sixty)
showred() {
  head -"$2" "$1"
  echo "   (every line with WRONG or FAIL:)"
  grep -aE 'WRONG|FAIL' "$1" || true
}
fail() { echo "FAIL: $*"; keeplogs; exit 1; }
# need FILE REGEX MIN WHAT: a suite that ran fewer cases than it should is red (a count that decides something comes from lines that were really there)
need() { local n; n=$(grep -cE "$2" "$1" || true); [[ $n -ge $3 ]] || fail "$4: $n lines of the form $2 where $3 are due"; }
step() { echo "== $* [${SECONDS}s]"; }
lap() { echo "   [${SECONDS}s since the start]"; }
full=0
suites=()
lanes=()
asynconly=0
# the suites that run through the suspended twins as well (ASYNC=1: tools/twins.pl --program makes their programs suspended): in --full, and alone with --async. A suite a-NAME is NAME in that form.
ASYNC_LANES=("a-live a-tx a-cache a-cancel a-canceller a-faults a-listen" "a-notices a-getters a-nullpar a-kill a-rows a-bytes a-cancelkill a-cachekill" "a-typesuuid a-typestime a-typesnum a-typesti a-typespar a-typesarr a-lists a-listsend a-listask a-listgate a-ranges a-exchange a-composites a-compsend a-compgate a-copycomp a-castloss a-typeslearn a-cancelkey a-cancelrace a-notsleak" "a-pooler a-model a-cancelmodel a-many a-cachetx a-copycut a-copycalls a-copyfake a-copyout a-copyto a-copyrows a-copyrules a-copylists a-copyask a-loopend a-copymem a-copytx")
while [[ $# -gt 0 ]]; do
  case $1 in
    --full) full=1 ;;
    --async) asynconly=1 ;;
    --suite) shift; suites+=("${1:?a suite name}") ;;
    --lane) shift; lanes+=("${1:?suite names}") ;;
    *) fail "usage: tests/run.sh [--full] [--async] [--suite NAME]... [--lane \"NAME NAME..\"]..." ;;
  esac
  shift
done
default=0
[[ $asynconly == 1 ]] && lanes=("${ASYNC_LANES[@]}")
if [[ ${#suites[@]} == 0 && ${#lanes[@]} == 0 ]]; then
  default=1
  # the lanes are balanced by time (seconds, on the quiet ARM64 runner with the five lanes side by side, before the suites of the pool had two lanes of their own: about 870, 750, 910, 740 and 750; the suites of the types, about two minutes together when quiet, are in the last two lanes); series, seriesx, serieskill, seriestx, seriesrev, seriesmodel, seriesmem and bytes are the earlier part
  if [[ $full == 1 ]]; then lanes=("obligations secrets onelean cachekill pooler series seriesx serieskill seriestx smallkill cache cachetx cancelrace" "parts cancelkey notices listen notsleak cancelkill cancelmodel cancel canceller cancelgap sendgap cancelser refused model getters many kill seriesrev seriesrev2 seriesmodel smallmodel seriesmem bytes" "serieskept smallkept seriesclose serieshg bookplants2 poolage" "poolblocks poolplants1 copycut copycalls copyfake copyout copyto copyrows copyrules copylists copyask loopend copymem" "poolplants2 poolplants3 poolcopy copytx copyplants1 lists listsend listask listgate ranges composites askplants castloss listplants" "seriesmc seriesnu serieskp seriespb seriesk2 smallk2 seriesexits nullpar typesnum typesarr typeslearn typesti scrub twins susp closeonce settings book bookplants1" "copyplants3 rangeplants compplants exchange compsend compgate copycomp" "compsendplants" "copycompplants" "exchangeplants1 exchangeplants2" "copyplants2 restlist pool typespar typesuuid typestime seriesdc serieswk seriesen seriesnn seriessw seriesbf seriesd2 seriesfp serieshp seriess1 seriesrf seriesrb seriesal seriesidle serieslate serieseight seriesbuf seriesnine serieswall seriesf1 serieslow seriesw1 seriespieces seriesfail smallwk"); else lanes=("obligations secrets onelean cachekill pooler series seriesx serieskill seriestx smallkill cache cachetx cancelrace" "parts cancelkey notices listen notsleak cancelkill cancelmodel cancel canceller cancelgap sendgap cancelser refused model getters many kill seriesrev seriesrev2 seriesmodel smallmodel seriesmem bytes" "serieskept smallkept seriesclose serieshg bookplants2 poolage" "poolblocks poolplants1 copycut copycalls copyfake copyout copyto copyrows copylists loopend copymem" "poolplants2 poolplants3 poolcopy copytx copyplants1 lists listsend listask listgate ranges composites askplants castloss listplants" "seriesmc seriesnu serieskp seriespb seriesk2 smallk2 seriesexits nullpar typesnum typesarr typeslearn typesti scrub twins susp closeonce settings book bookplants1 rangeplants compplants exchange exchangeplants1 exchangeplants2" "copyplants2 restlist pool typespar typesuuid typestime seriesdc serieswk seriesen seriesnn seriessw seriesbf seriesd2 seriesfp serieshp seriess1 seriesrf seriesrb seriesal seriesidle serieslate serieseight seriesbuf seriesnine serieswall seriesf1 serieslow seriesw1 seriespieces seriesfail smallwk"); fi
  suites=(live tx rows faults cachebench)
  # gate has the machine to itself: it takes 3.7 GB for the model of the whole program (one Lean at a time, tools/onelean.pl), too much beside other lanes in 4 GB
  [[ $full == 1 ]] && suites+=(gate bench)
fi
SRCS=$(ls src/*.clvr)
TESTS=$(ls tests/*/*.clvr)
nlaw=20; [[ $full == 1 ]] && nlaw=300

build() { # DIR [--release]: a test program of tests/DIR, built into out/test/DIR (or into $BOUT/DIR: the suites that run beside another one)
  local d=$1 o=${BOUT:-$OUT}
  shift
  mkdir -p "$o"
  if [[ ${ASYNC:-0} == 1 ]]; then
    # the same program with every waiting call of the client made suspended (tools/twins.pl --program): the suite then runs the program of the same name
    local a="$o/async/$d"
    mkdir -p "$a"
    perl tools/twins.pl --program "tests/$d/main.clvr" "$a/main.clvr" src/*.clvr > "$a/twins.log" 2>&1 || { cat "$a/twins.log"; fail "tools/twins.pl --program tests/$d"; }
    sed "s#path = \"../..\"#path = \"$PWD\"#" "tests/$d/clever.toml" > "$a/clever.toml"
    (cd "$a" && "$OLDPWD/$C" build --no-lock "$@" -o "$OLDPWD/$o/$d") > "$o/$d.build.log" 2>&1 || { cat "$o/$d.build.log"; fail "clever build tests/$d, suspended"; }
    return 0
  fi
  (cd "tests/$d" && "../../$C" build --no-lock "$@" -o "../../$o/$d") > "$o/$d.build.log" 2>&1 \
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
  tests/prover.sh "$f" "$OUT/prover" || fail "tests/prover.sh: tools/prove.sh takes a broken report for a proof"
  tools/heavy.sh tools/prove.sh "$f" "$OUT/laws.proofs.json" > "$log" 2>&1 \
    || { grep -vE '^proven|pgrep: command not found' "$log"; fail "clever prove $f"; }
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
  # only login.clvr and vault.clvr have a function with a secret parameter or a secret local. Of the two only
  # vault.clvr declassifies, at one place: a random number that is made to be sent (numberOf). All other
  # sites are the dependencies' (tests/declassify.expect)
  if grep -nE 'Secret<|declassify' $SRCS | grep -vE '^[^:]+:[0-9]+:\s*//' | grep -vE '^src/(login|vault).clvr:'; then
    fail "a secret type or a declassify outside src/login.clvr and src/vault.clvr"
  fi
  if grep -nE 'declassify\(' src/login.clvr | grep -vE '^[^:]+:[0-9]+:\s*//'; then fail "declassify in src/login.clvr"; fi
  [[ $(grep -vE '^\s*//' src/vault.clvr | grep -oE 'declassify\([^)]*\)') == 'declassify(tag[i])' ]] || fail "src/vault.clvr declassifies something else than the random number of numberOf"
  # a type with a secret field makes each function that is given one a secret function
  if perl -0ne 'while (/^(?:(?:internal|private|locked)\s+)*(?:data|class)\s+(\w+)\s*\((.*?)\)/msg) { print "$ARGV: $1\n" if $2 =~ /Secret/ }' src/vault.clvr src/pool.clvr src/rest.clvr src/book.clvr | grep .; then
    fail "a type of the pool has a Secret field"
  fi
  echo "   clever secrets clean; no secret outside src/login.clvr, src/vault.clvr and the dependencies; one declassify (the random number of numberOf)"

  step "clever.lock is current"
  [[ -f tests/unit/clever.lock ]] || fail "tests/unit/clever.lock is missing: read the package, then clever lock tests/unit --accept"
  if ! $C lock tests/unit > "$OUT/lock.log" 2>&1; then
    grep -qv '^toolchain:' "$OUT/lock.log" && { cat "$OUT/lock.log"; fail "clever.lock differs from the package: read the difference, then clever lock tests/unit --accept"; }
    echo "   note: the compiler differs from the one clever.lock was accepted with"
  fi
  echo "   tests/unit/clever.lock's pgclient surface matches"
}

# the declassify sites of the whole program, dependencies included (about 3 minutes, 3.7 GB seen with
# a limit of 4 GB: the gate proves their laws again, and says `prove fail` for what
# it shows unproven from outside: two ensures of clever-pgwire, the Eq and Ord laws of DateTime,
# Utf8Char and the value types of this package, and the 14 laws that its budget leaves open;
# docs/DESIGN.md, "The gate". The laws of this package are proven by the suites obligations and book)
suite_gate() {
  step "gate: the declassify sites"
  tools/prove.sh tests/gate/ord.clvr "$OUT/ord.proofs.json" > "$OUT/ord.prove.log" 2>&1 || { cat "$OUT/ord.prove.log"; fail "clever prove tests/gate/ord.clvr"; }
  tests/gate.sh "$OUT" > "$OUT/gate.judged" 2>&1 || { cat "$OUT/gate.log" "$OUT/gate.judged"; fail "clever gate"; }
  tests/gate.sh "$OUT" fakes || fail "tests/gate.sh takes a broken report for a pass"
  echo "   $(wc -l < tests/declassify.expect | tr -d ' ') audited declassify sites: the random numbers of a pool (src/vault.clvr), the others in clever-sasl and clever-kdf; no unsafe, sorry or axiom; $(head -1 tests/gate.expect) laws not proven there, as listed"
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
  tests/rows.sh "$OUT/rows/rows" > "$OUT/rows.log" 2>&1 || { showred "$OUT/rows.log" 40; fail "tests/rows"; }
  grep "^   rows" "$OUT/rows.log"
}

suite_tx() {
  step "tx: transactions: the state table, the rules, the races, begin() against the scripted server"
  build tx & build trand & build gh & wait
  PGPORT=5437 tests/pg.sh tests/tx.sh "$OUT/tx/tx" > "$OUT/tx.log" 2>&1 || { showred "$OUT/tx.log" 60; fail "tests/tx"; }
  grep "^   tx" "$OUT/tx.log"
}

suite_getters() {
  step "getters: every getter against every type, width and value (decoder)"
  build getters
  tests/getters.sh "$OUT/getters/getters" > "$OUT/getters.log" 2>&1 || { showred "$OUT/getters.log" 40; fail "tests/getters"; }
  cat "$OUT/getters.log"
}

suite_nullpar() {
  step "nullpar: the NULL of a parameter goes as its value goes (the same type, or open): every parameter function over neighbouring column types, five ways of sending, the types on the wire; a float for an integer place"
  build nullpar
  PGPORT=5555 tests/pg.sh tests/nullpar.sh "$OUT/nullpar/nullpar" > "$OUT/nullpar.log" 2>&1 || { showred "$OUT/nullpar.log" 40; fail "tests/nullpar"; }
  grep "nullpar" "$OUT/nullpar.log" | grep -v "^ok"
  need "$OUT/nullpar.log" '^   nullpar: 21 checks, 0 wrong' 1 "nullpar (the server)"
  need "$OUT/nullpar.log" '^nullpar wire: 12 functions, 0 wrong' 1 "nullpar (the wire)"
}

suite_typespar() {
  step "typespar: a timestamp, a timestamptz or a list sent as text with its type open is checked against the type the server describes (single call, hit, block, batch, pipeline; the session in a zone that is not UTC)"
  PGPORT=5544 tests/pg.sh tests/typespar.sh > "$OUT/typespar.log" 2>&1 || { showred "$OUT/typespar.log" 40; fail "tests/typespar"; }
  grep "^typespar" "$OUT/typespar.log" | sed 's/^/   /'
  need "$OUT/typespar.log" '^ok    .*: (single call|a hit|in a block|batch|pipeline|batch, the statement known|pipeline, the statement known)' 77 "typespar (the cases)"
  need "$OUT/typespar.log" '^ok    the built-in arrays of the rule are the server' 1 "typespar (the arrays)"
}

suite_typesarr() {
  step "typesarr: lists of one dimension (int8Array, textArray, uuidArray): the server as the oracle both ways, NULL, the quoting of every awkward character, 100,000 ids, the cache, 3,000,000 elements, malformed values against the scripted server"
  PGPORT=5550 tests/pg.sh tests/typesarr.sh > "$OUT/typesarr.log" 2>&1 || { showred "$OUT/typesarr.log" 40; fail "tests/typesarr"; }
  grep "typesarr:" "$OUT/typesarr.log"
  need "$OUT/typesarr.log" '^   typesarr: 27 checks, 0 wrong' 1 "typesarr (the server)"
  need "$OUT/typesarr.log" '^   typesarr: 70 checks, 0 wrong' 1 "typesarr (the scripted server)"
}

suite_lists() {
  copysuite lists 5591 "what is inside a value: lists of any type and dimension, and records: the server as the oracle"
  need "$OUT/lists.log" '^lists: 2675 right, 0 wrong' "$(forms)" "lists"
  local form opts
  for form in default via-c; do
    [[ $form == via-c && ${ASYNC:-0} == 1 ]] && continue
    opts=(); [[ $form == via-c ]] && opts=(--via-c)
    PGPORT=5592 tests/pg.sh tests/listbytes.sh "${opts[@]}" > "$OUT/listbytes.$form.log" 2>&1 || { showred "$OUT/listbytes.$form.log" 40; fail "tests/listbytes ($form)"; }
    grep '^listbytes: ' "$OUT/listbytes.$form.log" | sed "s/^/   $form: /"
    need "$OUT/listbytes.$form.log" '^listbytes: 82 built-in lists as in pg_type and 12 ranges and multiranges as in pg_range, 0 not' 1 "listbytes ($form)"
    need "$OUT/listbytes.$form.log" '^listbytes: 29724 values, the server takes 6[0-9]{3}, .*, 0 wrong' 1 "listbytes ($form)"
  done
}
suite_castloss() {
  copysuite castloss 5596 "what the casts that a refusal names do to a value: every pair of pg_cast, with awkward values"
  need "$OUT/castloss.log" '^castloss: 1015 right, 0 wrong' "$(forms)" "castloss"
  need "$OUT/castloss.log" '^   castloss: 327 lines, all as expected' "$(forms)" "castloss, the table"
}
suite_listsend() {
  copysuite listsend 5594 "lists of any type as parameters: the server as the oracle"
  need "$OUT/listsend.log" '^listsend: 718 right, 0 wrong' "$(forms)" "listsend"
  local form opts
  for form in default via-c; do
    [[ $form == via-c && ${ASYNC:-0} == 1 ]] && continue
    opts=(); [[ $form == via-c ]] && opts=(--via-c)
    PGPORT=5595 tests/pg.sh tests/listparts.sh "${opts[@]}" > "$OUT/listparts.$form.log" 2>&1 || { showred "$OUT/listparts.$form.log" 40; fail "tests/listparts ($form)"; }
    grep '^listparts: ' "$OUT/listparts.$form.log" | sed "s/^/   $form: /"
    need "$OUT/listparts.$form.log" '^listparts: 116 right, 0 wrong' 1 "listparts ($form)"
  done
}
suite_listask() {
  copysuite listask 5599 "lists whose type is asked for: every sort into every type, there and back, the calls, a pool, and through PgBouncer in transaction mode"
  need "$OUT/listask.log" '^listask: fits, cache [0-9]+: 885 right, 0 wrong' $((2 * $(forms))) "listask (fits)"
  need "$OUT/listask.log" '^listask: back, cache [0-9]+: 546 right, 0 wrong' $((2 * $(forms))) "listask (back)"
  need "$OUT/listask.log" '^listask: cases, cache [0-9]+: [0-9]+ right, 0 wrong' $((2 * $(forms))) "listask (cases)"
  need "$OUT/listask.log" '^listask: plain, cache [0-9]+: [0-9]+ right, 0 wrong' $((8 * $(forms))) "listask (through PgBouncer)"
  need "$OUT/listask.log" '^listask: pooled cases, cache [0-9]+: [0-9]+ right, 0 wrong' $((2 * $(forms))) "listask (cases, through PgBouncer)"
}
suite_listgate() {
  copysuite listgate 5525 "between the question for a type and the statement: limits, an ALTER, a cancel, the connection cut at every byte, answers that lie"
  need "$OUT/listgate.log" '^listgate: [a-z]+ [a-z]+ [0-9]+: [0-9]+ right, 0 wrong' $((58 * $(forms))) "listgate"
}
suite_ranges() {
  copysuite ranges 5601 "ranges and multiranges: read, sent and in the rows of COPY, against the server's own functions, and through PgBouncer"
  need "$OUT/ranges.log" '^ranges: values, cache [0-9]+: 2150 right, 0 wrong' $((2 * $(forms))) "ranges (values)"
  need "$OUT/ranges.log" '^ranges: cases, cache [0-9]+: 2057 right, 0 wrong' $((2 * $(forms))) "ranges (cases)"
  need "$OUT/ranges.log" '^ranges: change, cache [0-9]+: 35 right, 0 wrong' $((2 * $(forms))) "ranges (a place that changes)"
  need "$OUT/ranges.log" '^ranges: pooled, cache [0-9]+: 91 right, 0 wrong' $((2 * $(forms))) "ranges (through PgBouncer)"
}
suite_composites() {
  copysuite composites 5603 "composite types of the database, read: each field against the same value in a record, random types of any depth against to_jsonb(), types that change while a connection knows them, and through PgBouncer"
  need "$OUT/composites.log" '^composites: values, cache [0-9]+: 217 right, 0 wrong' $((2 * $(forms))) "composites (values)"
  need "$OUT/composites.log" '^composites: cases, cache [0-9]+: 24 right, 0 wrong' $((2 * $(forms))) "composites (cases)"
  need "$OUT/composites.log" '^composites: change, cache [0-9]+: 134 right, 0 wrong' $((2 * $(forms))) "composites (a type that changes)"
  need "$OUT/composites.log" '^composites: trees, cache [0-9]+: 324 right, 0 wrong' $((6 * $(forms))) "composites (random types)"
  need "$OUT/composites.log" '^composites: pooled values, cache [0-9]+: 217 right, 0 wrong' $((2 * $(forms))) "composites (values through PgBouncer)"
  need "$OUT/composites.log" '^composites: pooled change, cache [0-9]+: 134 right, 0 wrong' $((2 * $(forms))) "composites (a type that changes, through PgBouncer)"
}
suite_compplants() {
  step "compplants: each rule of the composites broken once"
  local log=$OUT/compplants.log
  PLANTFILE=tests/compplants.txt PGPORT=5604 GATE_PORT=6154 tests/copyplants.sh "$OUT/compplants" > "$log" 2>&1 || { showred "$log" 60; fail "tests/compplants"; }
  grep '^   copy plants: ' "$log"
  need "$log" '^   copy plant .*: red \(' "$(grep -vc '^#' tests/compplants.txt)" "compplants"
}
suite_compsend() {
  copysuite compsend 5540 "composite types of the database as parameters: every form against the server's own view of the value, each refusal by its words, types that change, a pool, and through PgBouncer"
  need "$OUT/compsend.log" '^compsend: (forms, cache [0-9]+: 185|pooled forms, cache [0-9]+: 176) right, 0 wrong' $((4 * $(forms))) "compsend (every form)"
  need "$OUT/compsend.log" '^compsend: (pooled )?changes, cache [0-9]+: 105 right, 0 wrong' $((4 * $(forms))) "compsend (types that change)"
  need "$OUT/compsend.log" '^compsend: pool, cache [0-9]+: 6 right, 0 wrong' $((2 * $(forms))) "compsend (a pool)"
  need "$OUT/compsend.log" '^compsend: (kept, cache 32: 395|kept, cache 0: 295|pooled kept, cache 32: 223|pooled kept, cache 0: 171) right, 0 wrong' $((4 * $(forms))) "compsend (statements that are kept)"
  need "$OUT/compsend.log" '^compsend: (known, cache 32: 159|pooled known, cache 32: 157|(pooled )?known, cache 0: 127) right, 0 wrong' $((4 * $(forms))) "compsend (what an entry knows of its places)"
  need "$OUT/compsend.log" '^compsend: (first, cache [0-9]+: 164|pooled first, cache [0-9]+: 106) right, 0 wrong' $((4 * $(forms))) "compsend (a type that is found for the first time)"
  need "$OUT/compsend.log" '^compsend: (pooled )?rests, cache [0-9]+: 11 right, 0 wrong' $((4 * $(forms))) "compsend (a pool that learns such a type)"
  need "$OUT/compsend.log" '^compsend: (back, cache [0-9]+: 184|pooled back, cache [0-9]+: 164) right, 0 wrong' $((4 * $(forms))) "compsend (a type that another session changes for a moment)"
  need "$OUT/compsend.log" '^compsend: (pooled )?blind, cache [0-9]+: 117 right, 0 wrong' $((4 * $(forms))) "compsend (a server without currtid2())"
  need "$OUT/compsend.log" '^compsend: (pooled )?storm, cache [0-9]+: 3 right, 0 wrong' $((4 * $(forms))) "compsend (a storm of changes)"
}
suite_compgate() {
  copysuite compgate 5542 "a composite type that is altered between any two messages of a statement that is given one: the right value is stored, or nothing"
  need "$OUT/compgate.log" '^compgate: (direct|pooled) .* 0 wrong' $((24 * $(forms))) "compgate"
  need "$OUT/compgate.log" '^compgate: wire: 36 flights' "$(forms)" "compgate, the messages"
}
suite_copycomp() {
  copysuite copycomp 5549 "composite types of the database in the rows of a COPY: every form against the same value as a parameter, each refusal by its words, types that change, a view, a pool, the messages, and through PgBouncer"
  need "$OUT/copycomp.log" '^copycomp: (pooled )?values: 913 right, 0 wrong' $((2 * $(forms))) "copycomp (every form)"
  need "$OUT/copycomp.log" '^copycomp: (pooled )?words: 90 right, 0 wrong' $((2 * $(forms))) "copycomp (what does not fit)"
  need "$OUT/copycomp.log" '^copycomp: (pooled )?limit: 56 right, 0 wrong' $((2 * $(forms))) "copycomp (200 types, and a buffer that is nearly full)"
  need "$OUT/copycomp.log" '^copycomp: (pooled )?changes: 1137 right, 0 wrong' $((2 * $(forms))) "copycomp (types that change)"
  need "$OUT/copycomp.log" '^copycomp: (pooled )?view: 128 right, 0 wrong' $((2 * $(forms))) "copycomp (a view)"
  need "$OUT/copycomp.log" '^copycomp: pool: 24 right, 0 wrong' "$(forms)" "copycomp (a pool)"
  need "$OUT/copycomp.log" '^copycomp: lost: (40|44) right, 0 wrong' $((4 * $(forms))) "copycomp (the session ends behind a refusal)"
  need "$OUT/copycomp.log" '^copycomp: lost: 12 right, 0 wrong' $((2 * $(forms))) "copycomp (the FATAL of a pooler)"
  need "$OUT/copycomp.log" '^copycomp: (pooled )?blind: 8 right, 0 wrong' $((2 * $(forms))) "copycomp (a server without currtid2())"
  need "$OUT/copycomp.log" '^copycomp: (direct|pooled) wire: 8 flights' $((2 * $(forms))) "copycomp (the messages)"
}
suite_copycompplants() {
  step "copycompplants: each rule of the composites in the rows of a COPY broken once"
  local log=$OUT/copycompplants.log
  COMPSEND_PARTS=forms PLANTFILE=tests/copycompplants.txt PGPORT=5548 tests/copyplants.sh "$OUT/copycompplants" > "$log" 2>&1 || { showred "$log" 60; fail "tests/copycompplants"; }
  cat "$log"
  need "$log" '^   copy plant .*: red \(' "$(grep -vc '^#' tests/copycompplants.txt)" "copycompplants"
}
suite_compsendplants() {
  step "compsendplants: each rule of the composites as parameters broken once"
  local log=$OUT/compsendplants.log
  PLANTFILE=tests/compsendplants.txt PGPORT=5541 GATE_PORT=6177 tests/copyplants.sh "$OUT/compsendplants" > "$log" 2>&1 || { showred "$log" 60; fail "tests/compsendplants"; }
  cat "$log"
  need "$log" '^   copy plant .*: red \(' "$(grep -vc '^#' tests/compsendplants.txt)" "compsendplants"
}
suite_exchange() {
  step "exchange: another server behind PgBouncer with the same oids for other types: the right value is stored, or nothing"
  local form
  : > "$OUT/exchange.log"
  for form in default via-c; do
    [[ $form == via-c && ${ASYNC:-0} == 1 ]] && continue
    PGPORT=5614 tests/pg.sh tests/exchange.sh $([[ $form == via-c ]] && echo --via-c) > "$OUT/exchange.$form.log" 2>&1 || { showred "$OUT/exchange.$form.log" 40; fail "tests/exchange ($form)"; }
    cat "$OUT/exchange.$form.log" >> "$OUT/exchange.log"
    grep "^exchange" "$OUT/exchange.$form.log" | sed "s/^/   $form: /"
  done
  need "$OUT/exchange.log" '^exchange (cases|matrix|turns|pool): [0-9]+ right, 0 wrong' $((5 * $(forms))) "exchange"
  need "$OUT/exchange.log" '^exchange matrix: mode [0-5] (kept|new): .* 0 stored wrong' $((12 * $(forms))) "exchange, the matrix"
}
exchangeplants() { # I
  step "exchangeplants$1: each rule of the check of the learned types broken once, part $1 of 2"
  local log=$OUT/exchangeplants$1.log
  PART="$1 2" PLANTFILE=tests/exchangeplants.txt PGPORT=$((5611 + $1)) tests/copyplants.sh "$OUT/exchangeplants$1" > "$log" 2>&1 || { showred "$log" 60; fail "tests/exchangeplants$1"; }
  grep "red$" "$log"
  local n; n=$(grep -vc '^#' tests/exchangeplants.txt)
  need "$log" '^   copy plant .*: red \(' $(((n + $1 - 1) / 2)) "exchangeplants$1"
}
suite_exchangeplants1() { exchangeplants 1; }
suite_exchangeplants2() { exchangeplants 2; }
suite_rangeplants() {
  step "rangeplants: each rule of the ranges broken once"
  local log=$OUT/rangeplants.log
  PLANTFILE=tests/rangeplants.txt PGPORT=5602 GATE_PORT=6153 tests/copyplants.sh "$OUT/rangeplants" > "$log" 2>&1 || { showred "$log" 60; fail "tests/rangeplants"; }
  grep '^   copy plants: ' "$log"
  need "$log" '^   copy plant .*: red \(' "$(grep -vc '^#' tests/rangeplants.txt)" "rangeplants"
}
suite_askplants() {
  step "askplants: each rule of the lists that are asked for broken once"
  local log=$OUT/askplants.log
  PLANTFILE=tests/askplants.txt PGPORT=5597 GATE_PORT=6152 tests/copyplants.sh "$OUT/askplants" > "$log" 2>&1 || { showred "$log" 60; fail "tests/askplants"; }
  grep '^   copy plants: ' "$log"
  need "$log" '^   copy plant .*: red \(' "$(grep -vc '^#' tests/askplants.txt)" "askplants"
}
suite_listplants() {
  step "listplants: each rule of the lists and records broken once"
  local log=$OUT/listplants.log
  PLANTFILE=tests/listplants.txt PGPORT=5593 tests/copyplants.sh "$OUT/listplants" > "$log" 2>&1 || { showred "$log" 60; fail "tests/listplants"; }
  grep '^   copy plants: ' "$log"
  need "$log" '^   copy plant .*: red \(' 106 "listplants"
}

suite_typestime() {
  step "typestime: date, timestamp, timestamptz and the calendar of the standard library both ways: the server as the oracle for the numbers, four TimeZone and DateStyle settings, every day of the window (--full: of the server's whole range)"
  build typestime
  # the whole range is 2,147,483,494 days: with a release build, four times as fast
  if [[ $full == 1 ]]; then BOUT="$OUT/release" build typestime --release; fi
  TYPESTIME_FULL=$full PGPORT=5551 tests/pg.sh tests/typestime.sh "$OUT/typestime/typestime" "$OUT/release/typestime/typestime" > "$OUT/typestime.log" 2>&1 || { showred "$OUT/typestime.log" 40; fail "tests/typestime"; }
  grep "typestime:" "$OUT/typestime.log"
  need "$OUT/typestime.log" '^   typestime: 24 checks, 0 wrong' 1 "typestime (the server)"
  need "$OUT/typestime.log" '^   typestime: 3 checks, 0 wrong' 1 "typestime (the widths against the scripted server)"
  need "$OUT/typestime.log" '^   typestime: 1 checks, 0 wrong' 1 "typestime (the days)"
}

suite_typeslearn() {
  step "typeslearn: learnTypes(): an enum, citext, a domain over text and the lists of them are read as text after it, refused with the way out before it; the places for a list; the failure texts by what a type is over; a type dropped and made again; a role that may not read the catalogue; never run in secret"
  PGPORT=5557 tests/pg.sh tests/typeslearn.sh > "$OUT/typeslearn.log" 2>&1 || { showred "$OUT/typeslearn.log" 40; fail "tests/typeslearn"; }
  grep "typeslearn:\|learnTypes:" "$OUT/typeslearn.log"
  need "$OUT/typeslearn.log" '^   typeslearn: [0-9]+ checks, 0 wrong' 2 "typeslearn (the server and the scripted server)"
  need "$OUT/typeslearn.log" '^   learnTypes: the query of the catalogue is in one place' 1 "typeslearn (never in secret)"
}

suite_typesnum() {
  step "typesnum: numeric as a value (PgNumeric): the server as the oracle both ways (3,000 values over ten kinds of computation, units() at four scales, the ends of I64, pgNumeric() written and divided by the server), every malformed form against the scripted server"
  build typesnum
  PGPORT=5556 tests/pg.sh tests/typesnum.sh "$OUT/typesnum/typesnum" > "$OUT/typesnum.log" 2>&1 || { showred "$OUT/typesnum.log" 40; fail "tests/typesnum"; }
  grep "typesnum:" "$OUT/typesnum.log"
  need "$OUT/typesnum.log" '^   typesnum: 7 checks, 0 wrong' 1 "typesnum (the server)"
  need "$OUT/typesnum.log" '^   typesnum: [0-9]+ checks, 0 wrong' 2 "typesnum (the scripted server)"
}

suite_susp() {
  step "susp: the suspended calls of one connection against PostgreSQL 17, built by default and through C: a call ends when the server answers, a limit strikes, a cancel from another task, a notification, 16 MiB sent, 16 tasks"
  build susp
  BOUT="$OUT/viac" build susp --via-c
  build hold
  PGPORT=5563 tests/pg.sh tests/susp.sh "$OUT/susp/susp" "$OUT/viac/susp/susp" "$OUT/hold/hold" > "$OUT/susp.log" 2>&1 || { showred "$OUT/susp.log" 40; fail "tests/susp"; }
  grep "susp" "$OUT/susp.log"
  need "$OUT/susp.log" '^   susp \((default|via-c)\): susp: [0-9]+ checks, 0 wrong' 2 "susp (by default and through C)"
  need "$OUT/susp.log" "^   susp \\(hold\\): hold: [0-9]+ checks, 0 wrong" 1 "susp (the last receive of a cancel, one thread)"
}

# one suite of COPY by default, and through C where that is asked (not for the suspended form, which has a run of its own): NAME PORT TITLE
copysuite() {
  local n=$1 port=$2 form b
  step "$n: $3"
  : > "$OUT/$n.log"
  for form in default via-c; do
    [[ $form == via-c && ${ASYNC:-0} == 1 ]] && continue
    b=$OUT/$n/$n
    if [[ $form == via-c ]]; then BOUT="$OUT/viac" build "$n" --via-c; b=$OUT/viac/$n/$n; else build "$n"; fi
    PGPORT=$port tests/pg.sh "tests/$n.sh" "$b" > "$OUT/$n.$form.log" 2>&1 || { showred "$OUT/$n.$form.log" 40; fail "tests/$n ($form)"; }
    cat "$OUT/$n.$form.log" >> "$OUT/$n.log"
    grep -E "^ *$n.* wrong" "$OUT/$n.$form.log" | sed "s/^ */   $form: /"
  done
}
forms() { [[ ${ASYNC:-0} == 1 ]] && echo 1 || echo 2; }
suite_copycut() {
  copysuite copycut 5575 "COPY FROM STDIN cut after every byte, ended behind every message and while its commit waits"
  need "$OUT/copycut.log" '^   copycut [a-z0-9-]+: [0-9]+ cases, .* 0 wrong; ' $((15 * $(forms))) "copycut"
}
suite_copycalls() {
  copysuite copycalls 5576 "each line of the table of COPY against PostgreSQL"
  need "$OUT/copycalls.log" '^copycalls: 20[5-9] right, 0 wrong' "$(forms)" "copycalls"
}
suite_copyfake() {
  copysuite copyfake 5577 "COPY against a scripted server that judges the client"
  need "$OUT/copyfake.log" '^copyfake: 9[0-9][0-9] right, 0 wrong' "$(forms)" "copyfake"
}
suite_copyrows() {
  copysuite copyrows 5583 "typed rows against INSERT, every function against every type of column"
  need "$OUT/copyrows.log" '^copyrows: 1333 right, 0 wrong' "$(forms)" "copyrows"
}
suite_copyrules() {
  copysuite copyrules 5584 "the rules of typed rows: refused values among good rows, rows and connections used twice, limits"
  need "$OUT/copyrules.log" '^copyrules: 365 right, 0 wrong' "$(forms)" "copyrules"
}
suite_copylists() {
  copysuite copylists 5598 "lists in typed rows against COPY as text and INSERT, every function in a block against every type of element, the rules one by one, and through PgBouncer"
  need "$OUT/copylists.log" '^copylists: 2200 right, 0 wrong' "$(forms)" "copylists"
  need "$OUT/copylists.log" '^copylists through PgBouncer: 125 right, 0 wrong' "$(forms)" "copylists, pooled"
}
suite_copyto() {
  copysuite copyto 5588 "COPY TO STDOUT, each line of its table against PostgreSQL, and what becomes of the cancel that leaves it"
  need "$OUT/copyto.log" '^copyto: 4[0-9][0-9] right, 0 wrong' "$(forms)" "copyto"
}
suite_copyout() {
  copysuite copyout 5582 "what a COPY did outside the database: copyFrom() against exec() and the file on the server"
  need "$OUT/copyout.log" '^copyout: [0-9]+ right, 0 wrong' "$(forms)" "copyout"
}
suite_copymem() {
  copysuite copymem 5579 "400 MB through COPYs of bytes and of typed rows on a heap of 4 MiB"
  need "$OUT/copymem.log" '^copymem: .*, 0 wrong' "$(forms)" "copymem"
  copysuite copywide 5585 "one typed row of 200 MB on a heap of 500 MiB"
  need "$OUT/copywide.log" '^copywide: .*, 0 wrong' "$(forms)" "copywide"
}
suite_copyask() {
  copysuite copyask 5589 "the question of copyRows(): tables, views and roles against copyFrom(), a table exchanged meanwhile, input functions"
  need "$OUT/copyask.log" '^copyask: own: 37 right, 0 wrong' "$(forms)" "copyask (own)"
  need "$OUT/copyask.log" '^copyask: same: 266 right, 0 wrong' "$(forms)" "copyask (same)"
  need "$OUT/copyask.log" '^copyask: swap: 1 right, 0 wrong' $((3 * $(forms))) "copyask (swap)"
}
suite_loopend() {
  copysuite loopend 5590 "a loop over next() that ended too early is never followed by ok() true: copyTo() and query(), 17 ways to end"
  need "$OUT/loopend.log" '^loopend: 237 right, 0 wrong' "$(forms)" "loopend"
}
suite_copytx() {
  if [[ $(printf '%s\n' 1.26.2 "$(poolver)" | sort -V | head -1) != 1.26.2 ]]; then
    step "copytx: COPY behind PgBouncer in transaction mode, outside a transaction"
    echo "   copytx: NOT TESTED: it needs PgBouncer 1.26.2 or later (PGBOUNCER names the program), this is $(poolver)"
    return 0
  fi
  copysuite copytx 5587 "COPY behind PgBouncer in transaction mode, outside a transaction: twelve clients on three connections"
  need "$OUT/copytx.log" '^copytx: .* 0 wrong: ok$' "$(forms)" "copytx"
}
suite_poolcopy() {
  step "poolcopy: COPYs of a pool, each compared with the rows, directly and behind PgBouncer, blocking and suspended, by default and through C"
  PGPORT=5578 tests/pool.sh "$OUT/poolcopy" copy > "$OUT/poolcopy.log" 2>&1 || { showred "$OUT/poolcopy.log" 60; fail "tests/pool copy"; }
  grep "^pool copy" "$OUT/poolcopy.log" | sed 's/^/   /'
  need "$OUT/poolcopy.log" '^pool copy: .* 0 wrong, .*: ok$' 8 "poolcopy"
}
# the rules of COPY broken one at a time, in three parts: PART COUNT PGPORT CUT_PORT FAKE_PORT
copyplants() {
  step "copyplants$1: each rule of COPY broken once, part $1 of 3"
  local log=$OUT/copyplants$1.log
  PART="$1 3" PGPORT=$3 CUT_PORT=$4 FAKE_PORT=$5 CPG_PX=$((5713 + 7 * $1)) tests/copyplants.sh "$OUT/copyplants$1" > "$log" 2>&1 || { showred "$log" 60; fail "tests/copyplants"; }
  grep '^   copy plants: ' "$log"
  need "$log" '^   copy plant .*: red \(' "$2" "copyplants$1"
}
suite_copyplants1() { copyplants 1 56 5580 6134 6137; }
suite_copyplants2() { copyplants 2 56 5581 6138 6141; }
suite_copyplants3() { copyplants 3 56 5586 6146 6149; }

suite_restlist() {
  step "restlist: what becomes of every field of a connection in a pool"
  tests/restlist.sh > "$OUT/restlist.log" 2>&1 || { showred "$OUT/restlist.log" 20; fail "tests/restlist"; }
  cat "$OUT/restlist.log"
  need "$OUT/restlist.log" '^   restlist: (11 controls red|[0-9]+ fields, )' 2 "restlist"
}

suite_onelean() {
  step "onelean: one Lean at a time"
  tests/onelean.sh "$OUT/onelean" > "$OUT/onelean.log" 2>&1 || { showred "$OUT/onelean.log" 20; fail "tests/onelean"; }
  cat "$OUT/onelean.log"
  need "$OUT/onelean.log" '^   onelean: (arguments|7 plants red)' 2 "onelean"
}

suite_pool() {
  step "pool: against the real server and a scripted one, blocking and suspended"
  local form cases="table types learn calls cases reset bouncer" log=$OUT/pool.log
  : > "$log"
  export PGPORT=5533 SRV_PORT=6533
  for form in 0 1; do
    ASYNC=$form tests/pool.sh "$OUT/pool$form" $cases >> "$log" 2>&1 || { showred "$log" 60; fail "tests/pool (ASYNC=$form)"; }
  done
  unset PGPORT SRV_PORT
  grep -vE '^left ' "$log" | cut -c1-240 | sed 's/^/   /'
  need "$log" '^pool table: 68 rows ok' 2 "pool (the table)"
  need "$log" '^pool types: 116 right, 0 wrong' 2 "pool (what the server fixed for one user)"
  need "$log" '^pool bouncer: 15 right, 0 wrong' 2 "pool (behind PgBouncer that keeps statements)"
  need "$log" '^pool bouncer: 14 right, 0 wrong' 2 "pool (behind PgBouncer that keeps none)"
  need "$log" '^pool herd (blocking|suspended), (Always|Never), SET LOCAL: 11520 of 11520 right, 0 wrong .*: ok$' 8 "pool (24 tasks behind PgBouncer)"
  need "$log" '^pool herd .*, control with (SET|the cache): .*: ok$' 6 "pool (24 tasks behind PgBouncer: the controls go wrong)"
  need "$log" '^pool learn: 17 right, 0 wrong' 2 "pool (learnTypes)"
  need "$log" '^pool cases: 36 right, 0 wrong' 2 "pool (the cases)"
  need "$log" '^pool calls: 93 right, 0 wrong' 2 "pool (single calls)"
  need "$log" '^pool reset: 75 right, 0 wrong' 2 "pool (the reset)"
}
suite_poolblocks() {
  step "poolblocks: blocks, random ones too, a crowd, cancels, crashes, the memory, the cost of the suspended form; both forms, by default and through C"
  local log=$OUT/poolblocks.log
  : > "$log"
  export PGPORT=5534 SRV_PORT=6543 STRIKES=$([[ $full == 1 ]] && echo 800 || echo 300)
  # these hold both forms in themselves
  CHAOS=$([[ $full == 1 ]] && echo 14 || echo 4) FUZZ=$([[ $full == 1 ]] && echo '900 6' || echo '150 2') tests/pool.sh "$OUT/poolblocks" line blocks sought swap fuzz viac crowd strike chaos memory ratio >> "$log" 2>&1 || { showred "$log" 60; fail "tests/pool"; }
  unset PGPORT SRV_PORT STRIKES
  grep -vE '^left ' "$log" | cut -c1-240 | sed 's/^/   /'
  need "$log" '^pool blocks: 267 right, 0 wrong' 1 "poolblocks (blocks)"
  need "$log" '^pool sought (blocking|suspended): 57 right, 0 wrong' 2 "poolblocks (types that are learned again)"
  need "$log" '^pool swap: [0-9]+ blocks, 0 bad, .*: ok$' 2 "poolblocks (another connection in the block's place)"
  need "$log" '^pool fuzz: 0 bad, .*: ok$' 12 "poolblocks (random blocks)"
  need "$log" '^via C, (blocking|suspended): pool calls: 93 right, 0 wrong' 2 "poolblocks (single calls through C)"
  need "$log" '^via C, (blocking|suspended): pool cases: 36 right, 0 wrong' 2 "poolblocks (the cases through C)"
  need "$log" '^via C: pool blocks: 267 right, 0 wrong' 1 "poolblocks (blocks through C)"
  need "$log" '^via C: pool crowd (blocking|suspended).*: ok$' 2 "poolblocks (the crowd through C)"
  need "$log" '^pool chaos .*: ok$' 4 "poolblocks (the chaos)"
  need "$log" '^pool line: 5 right, 0 wrong' 1 "poolblocks (the line)"
  need "$log" '^pool crowd (blocking|suspended).*: ok$' 2 "poolblocks (the crowd)"
  need "$log" '^pool strike .*, 0 the next user.s, .*: ok$' 6 "poolblocks (a cancel of the last user)"
  need "$log" '^pool memory .*: ok$' 4 "poolblocks (the memory)"
  need "$log" '^pool ratio: .*: ok$' 1 "poolblocks (the ratio)"
}
suite_poolage() {
  step "poolage: ages, the question before lending, tend(), shut() at every moment, a password that changes, inserts through a proxy that goes silent; both forms, by default and through C"
  local form log=$OUT/poolage.log
  : > "$log"
  export PGPORT=5535 SRV_PORT=6553
  for form in 0 1; do
    ASYNC=$form tests/pool.sh "$OUT/poolage$form" age look >> "$log" 2>&1 || { showred "$log" 60; fail "tests/pool (ASYNC=$form)"; }
  done
  ONCE=$([[ $full == 1 ]] && echo '15000 4' || echo '6000 2') tests/pool.sh "$OUT/poolage" tend once viacage >> "$log" 2>&1 || { showred "$log" 60; fail "tests/pool"; }
  unset PGPORT SRV_PORT
  cut -c1-300 "$log" | sed 's/^/   /'
  need "$log" '^pool age: 32 right, 0 wrong' 2 "poolage (ages, figures, another password)"
  need "$log" '^pool look: 44 right, 0 wrong' 2 "poolage (the question)"
  need "$log" '^pool tend: 56 right, 0 wrong' 2 "poolage (tend and shut)"
  need "$log" '^pool once: .*, 0 wrong; .*: ok$' 8 "poolage (each insert compared with the rows)"
  need "$log" '^via C, (blocking|suspended): pool age: 32 right, 0 wrong' 2 "poolage (ages through C)"
  need "$log" '^via C, (blocking|suspended): pool look: 44 right, 0 wrong' 2 "poolage (the question through C)"
  need "$log" '^via C: pool tend: 56 right, 0 wrong' 2 "poolage (tend and shut through C)"
  need "$log" '^via C: pool once: .*, 0 wrong; .*: ok$' 4 "poolage (inserts through C)"
}
# the plants of the pool in three parts: PART LINES
poolplants() {
  step "poolplants$1: each rule of the pool broken once, part $1 of 3"
  local log=$OUT/poolplants$1.log
  PART="$1 3" ONCE="4000 1" PGPORT=$((5535 + $1)) SRV_PORT=$((6553 + 10 * $1)) tests/pool.sh "$OUT/poolplants$1" plants > "$log" 2>&1 || { showred "$log" 60; fail "tests/pool plants"; }
  grep '^   pool plants: ' "$log"
  need "$log" '^   pool plant .*: (red \(|NOT TESTED: )' "$2" "poolplants$1"
}
suite_poolplants1() { poolplants 1 53; }
suite_poolplants2() { poolplants 2 53; }
suite_poolplants3() { poolplants 3 53; }

suite_book() {
  step "book: the pool's book: laws, single steps, the simulation with $([[ $full == 1 ]] && echo 100 || echo 30) schedules in each of 28 ways, a model in another language, real threads"
  BOOK_OUT=$OUT/book SEEDS=$([[ $full == 1 ]] && echo 100 || echo 30) MODEL_SECS=$([[ $full == 1 ]] && echo 20 || echo 4) THREADS_LONG=$full tests/book.sh laws cases sim model threads > "$OUT/book.log" 2>&1 || { showred "$OUT/book.log" 40; fail "tests/book"; }
  grep "^   book" "$OUT/book.log"
  need "$OUT/book.log" '^   book: 58 laws proven of 58' 1 "book (the laws)"
  need "$OUT/book.log" '^   book cases: [0-9]+ checks, 0 wrong' 1 "book (single steps)"
  need "$OUT/book.log" '^   book sim: ([0-9]+ schedules in 28 ways|all [0-9]+ events)' 2 "book (the simulation)"
  need "$OUT/book.log" '^   book model: ([0-9]+ steps in|a ring that)' 2 "book (the model)"
  need "$OUT/book.log" '^   book threads: ([0-9]+ ways, nobody late|a bell that)' 2 "book (the threads)"
}
# the plants of the book in two parts
bookplants() {
  step "bookplants$1: each rule of the book broken once, part $1 of 2"
  local log=$OUT/bookplants$1.log
  PART="$1 2" BOOK_OUT=$OUT/bookplants$1 tests/book.sh plants > "$log" 2>&1 || { showred "$log" 40; fail "tests/book plants"; }
  grep '^   book plants: ' "$log"
  need "$log" '^   plant .*: red \(' 76 "bookplants$1"
}
suite_bookplants1() { bookplants 1; }
suite_bookplants2() { bookplants 2; }

suite_closeonce() {
  step "closeonce: a socket is closed once, whichever copy of the connection closes it: 11 ways, by default and through C, blocking and suspended; without the repair other connections are hit"
  PGPORT=5570 tests/pg.sh tests/closeonce.sh > "$OUT/closeonce.log" 2>&1 || { showred "$OUT/closeonce.log" 60; fail "tests/closeonce"; }
  grep "^   closeonce" "$OUT/closeonce.log"
  need "$OUT/closeonce.log" '^   closeonce \[(default|via-c), (blocking|suspended)\]: 142 checks, 0 wrong; [0-9]+ sessions were opened, the server saw [0-9]+ end: ok$' 4 "closeonce"
  PGPORT=5571 tests/pg.sh tests/closeonce.sh nofix > "$OUT/closeonce.nofix.log" 2>&1 || { showred "$OUT/closeonce.nofix.log" 40; fail "tests/closeonce nofix: other connections must be hit without the repair"; }
  grep "^   closeonce" "$OUT/closeonce.nofix.log"
  need "$OUT/closeonce.nofix.log" '^   closeonce nofix \[(settle|transaction), (blocking|suspended)\]: in (12|15) of 33 cases another connection was hit$' 4 "closeonce nofix (red without the repair)"
}

suite_settings() {
  step "settings: what a cached text keeps when a setting changes, on one connection and between two clients of PgBouncer (as README says it)"
  build settings
  PGPORT=5572 tests/pg.sh tests/settings.sh "$OUT/settings/settings" > "$OUT/settings.log" 2>&1 || { showred "$OUT/settings.log" 60; fail "tests/settings"; }
  grep "settings: " "$OUT/settings.log"
  need "$OUT/settings.log" '^   settings: (18|4) checks, 0 wrong$' 2 "settings (one connection, two clients)"
}

suite_twins() {
  step "twins: the suspended calls are what tools/twins.pl derives from the blocking ones, and the tool stops at what it does not know"
  tests/twins.sh > "$OUT/twins.log" 2>&1 || { showred "$OUT/twins.log" 40; fail "tests/twins"; }
  grep "twins" "$OUT/twins.log"
  need "$OUT/twins.log" '^   twins: [0-9]+ functions in [0-9]+ files, derived again' 1 "twins (derived again, byte for byte)"
  need "$OUT/twins.log" '^   twins control (changed|receiver|blocking|missing|notwin|helper|othername|notcore|instring|indented|public|digest|capname|innerbrace|handcall|handwait|locked|hidden)' 18 "twins (the sixteen controls)"
}

suite_scrub() {
  step "scrub: what a login leaves in memory: the keys of the SCRAM exchange and the password forms, in the dead stack and in the other writable memory, in the default and the release build; the plant (--release --no-zeroize-secrets) must show them"
  PGPORT=5562 SCRUB_OUT="$OUT/scrub" tests/pg.sh tests/scrub.sh > "$OUT/scrub.log" 2>&1 || { showred "$OUT/scrub.log" 40; fail "tests/scrub"; }
  grep "scrub" "$OUT/scrub.log"
  need "$OUT/scrub.log" '^   scrub (default|release): after the login 0 keys' 2 "scrub (the default and the release build: nothing left)"
  need "$OUT/scrub.log" '^   scrub plant .*the scan sees what is left' 1 "scrub (the plant is seen)"
}

suite_typesti() {
  step "typesti: time and interval as values: the server as the oracle both ways in a session in New York and in each IntervalStyle, the places of a value, the edges and the infinities, widths against the scripted server"
  build typesti
  PGPORT=5560 tests/pg.sh tests/typesti.sh "$OUT/typesti/typesti" > "$OUT/typesti.log" 2>&1 || { showred "$OUT/typesti.log" 40; fail "tests/typesti"; }
  grep "typesti:" "$OUT/typesti.log"
  need "$OUT/typesti.log" '^   typesti: [0-9]+ checks, 0 wrong' 2 "typesti (the server, the scripted server)"
}

suite_typesuuid() {
  step "typesuuid: the uuid as a value: the server as the oracle both ways, NULL, every other getter, every way a row is read, widths 0 to 20 against the scripted server"
  build typesuuid
  PGPORT=5545 tests/pg.sh tests/typesuuid.sh "$OUT/typesuuid/typesuuid" > "$OUT/typesuuid.log" 2>&1 || { showred "$OUT/typesuuid.log" 40; fail "tests/typesuuid"; }
  grep "typesuuid:" "$OUT/typesuuid.log"
  need "$OUT/typesuuid.log" '^   typesuuid: 15 checks, 0 wrong' 1 "typesuuid (the server)"
  need "$OUT/typesuuid.log" '^   typesuuid: 2 checks, 0 wrong' 1 "typesuuid (the scripted server)"
}

suite_cache() {
  step "cache: the statement cache: the scripted server, the real server, and the suites' own programs with the cache on"
  build cache & build model & build fixes & build second & build table & wait
  PGPORT=5438 tests/pg.sh tests/cache.sh "$OUT/cache/cache" > "$OUT/cache.log" 2>&1 || { showred "$OUT/cache.log" 60; fail "tests/cache"; }
  grep "^   cache" "$OUT/cache.log"
  need "$OUT/cache.log" '^   cache [A-Za-z0-9-]+: ok( |$)' 38 "cache (scripted scenarios)"
  need "$OUT/cache.log" '^   cache (live|types|mem): [0-9]+ checks, 0 wrong' 3 "cache (live, types, mem)"
  # the programs of other suites with the cache on: the answers must be the same
  PGPORT=5439 CPG_CACHE=3 tests/pg.sh tests/cachesuites.sh "$OUT" > "$OUT/cache.suites.log" 2>&1 || { showred "$OUT/cache.suites.log" 30; fail "the suites' own programs with the cache on"; }
  grep "^   " "$OUT/cache.suites.log"
}

suite_series() {
  step "series: batch, pipeline and script: the real server, the cache off and on"
  build series
  PGPORT=5441 tests/pg.sh tests/series.sh "$OUT/series/series" > "$OUT/series.log" 2>&1 || { showred "$OUT/series.log" 60; fail "tests/series"; }
  grep "^   series" "$OUT/series.log"
  need "$OUT/series.log" '^   series live \(cache [03]\): 21 checks, 0 wrong' 2 "series"
}

suite_seriesmc() {
  step "seriesmc: PREPARE TRANSACTION without a block, a COMMIT that fails in a block, a script that fails with 40001, every way out, close() too"
  build seriesmc
  PGPORT=5470 tests/pg.sh tests/seriesr5.sh mc "$OUT/seriesmc/seriesmc" > "$OUT/seriesmc.sh.log" 2>&1 || { showred "$OUT/seriesmc.sh.log" 40; fail "tests/seriesmc"; }
  grep "^   seriesmc" "$OUT/seriesmc.sh.log"
  need "$OUT/seriesmc.sh.log" '^   seriesmc: [0-9]+ lines, HIDDEN 0, false with an empty err\(\) and a row kept 0' 1 "seriesmc"
}
suite_seriesnu() {
  step "seriesnu: the reading loop over a pipeline that fails with 40001, without err() between the results, then finish(), rollback(), exec()"
  build seriesnu
  PGPORT=5471 tests/pg.sh tests/seriesr5.sh nu "$OUT/seriesnu/seriesnu" > "$OUT/seriesnu.sh.log" 2>&1 || { showred "$OUT/seriesnu.sh.log" 40; fail "tests/seriesnu"; }
  grep "^   seriesnu" "$OUT/seriesnu.sh.log"
  need "$OUT/seriesnu.sh.log" '^   seriesnu: 42 cases, HIDDEN [0-9]+; HIDDEN after the exceptions: 0' 1 "seriesnu"
}
suite_serieskp() {
  step "serieskp: fixed cases of what was kept, the server's bytes cut after 1 to 420, four ways that end by rollback()"
  build serieskp
  PGPORT=5472 tests/pg.sh tests/seriesr5.sh kp "$OUT/serieskp/serieskp" > "$OUT/serieskp.sh.log" 2>&1 || { showred "$OUT/serieskp.sh.log" 40; fail "tests/serieskp"; }
  grep "^   serieskp" "$OUT/serieskp.sh.log"
  need "$OUT/serieskp.sh.log" 'HIDDEN 0' 4 "serieskp (every way, HIDDEN 0)"
}
suite_seriespb() {
  step "seriespb: the BEGIN of begin() or transaction() cancelled in the server, a pipeline, a block, single calls"
  build seriespb
  PGPORT=5473 tests/pg.sh tests/seriesr5.sh pb "$OUT/seriespb/seriespb" > "$OUT/seriespb.sh.log" 2>&1 || { showred "$OUT/seriespb.sh.log" 40; fail "tests/seriespb"; }
  grep "^   seriespb" "$OUT/seriespb.sh.log"
  need "$OUT/seriespb.sh.log" 'HIDDEN 0$' 6 "seriespb (six ways, HIDDEN 0)"
}
suite_seriesk2() {
  step "seriesk2: test k2: 50 kinds of statement, 1 to 166 of them, 11 contexts, half without err() between the results; no cut, cut to the server, cut to the client, the session killed"
  build seriesk2
  local rounds=60 seeds="1"
  [[ $full == 1 ]] && { rounds=1200; seeds="1 2"; }
  PGPORT=5474 tests/pg.sh tests/seriesk2.sh "$OUT/seriesk2/seriesk2" $rounds $seeds > "$OUT/seriesk2.sh.log" 2>&1 || { showred "$OUT/seriesk2.sh.log" 60; fail "tests/seriesk2"; }
  grep "^   seriesk2" "$OUT/seriesk2.sh.log"
  need "$OUT/seriesk2.sh.log" 'HIDDEN [0-9]+, false' 12 "seriesk2 (3 kinds x 4 modes)"
  need "$OUT/seriesk2.sh.log" 'retryable [0-9]+ of which wrong 0, HIDDENRB 0' 4 "seriesk2 (4 modes: no wrong isRetryable(), no HIDDENRB)"
}

suite_seriesdc() {
  step "seriesdc: a BEGIN that fails, close() with the last result open, a float taken for text with a failure of the server, an unseen failure of another kind, PREPARE TRANSACTION with a name in use"
  build seriesdc
  PGPORT=5475 tests/pg.sh tests/seriesdc.sh "$OUT/seriesdc/seriesdc" > "$OUT/seriesdc.sh.log" 2>&1 || { showred "$OUT/seriesdc.sh.log" 40; fail "tests/seriesdc"; }
  grep "^   seriesdc" "$OUT/seriesdc.sh.log"
  need "$OUT/seriesdc.sh.log" '^   seriesdc: [0-9]+ tagged lines, 0 BAD, HIDDEN or EMPTY; sections: 7 of 7, end line 1' 1 "seriesdc"
}
suite_seriesexits() {
  step "seriesexits: one enumeration over the exits of a series: every exit x every phase x 3 kinds x 3 contexts x 3 lists, the table of states as the oracle"
  build seriesexits
  PGPORT=5476 tests/pg.sh tests/seriesexits.sh "$OUT/seriesexits/seriesexits" > "$OUT/seriesexits.sh.log" 2>&1 || { showred "$OUT/seriesexits.sh.log" 40; fail "tests/seriesexits"; }
  grep "^   seriesexits" "$OUT/seriesexits.sh.log"
  need "$OUT/seriesexits.sh.log" 'seriesexits: [0-9]+ cases, HIDDEN 0, EMPTY 0, UNUSABLE 0, SLOW 0' 1 "seriesexits"
  need "$OUT/seriesexits.sh.log" 'seriesexits steps: [0-9]+ cases of [0-9]+ each with every public call after its exit, 0 hung, 0 wrong' 1 "seriesexits steps"
}

suite_serieswk() {
  step "serieswk: random walks over the whole API; no cut, a BEGIN that fails, the connection ends while a rest waits, cuts, the session killed (a point in the walk). then behind a pooler. The seven modes run side by side, each with a PostgreSQL and ports of its own, three at a time"
  build serieswk
  local rounds=60 seeds="1" modes=(0 x w c s n b) i=0 m pids=() bad=0
  [[ $full == 1 ]] && { rounds=1200; seeds="1 2"; }
  [[ -n ${WK_SEEDS:-} ]] && seeds=$WK_SEEDS
  [[ -n ${WK_ROUNDS:-} ]] && rounds=$WK_ROUNDS
  for m in "${modes[@]}"; do
    # (the ports: PGPORT, +300, +301, +302 of one run are 5 apart from the next run's)
    WK_POOL=$([[ $m == b ]] && echo 1) WK_MODES=$m PGPORT=$((5600 + 5 * i)) tests/pg.sh tests/serieswk.sh "$OUT/serieswk/serieswk" $rounds $seeds > "$OUT/serieswk.sh.$m.log" 2>&1 &
    pids+=($!)
    i=$((i + 1))
    # not more at once than the CPUs carry
    [[ $((i % ${WK_PAR:-3})) != 0 ]] || { wait "${pids[@]}" || true; pids=(); }
  done
  wait "${pids[@]}" 2> /dev/null || true
  : > "$OUT/serieswk.sh.log"
  for m in "${modes[@]}"; do cat "$OUT/serieswk.sh.$m.log" >> "$OUT/serieswk.sh.log"; done
  grep -a "^   serieswk" "$OUT/serieswk.sh.log" | grep -v "^   serieswk mode [0-9a-z]: $" || true
  grep -a "STOPPED\|NO SUMMARY\|WRONG" "$OUT/serieswk.sh.log" || true
  for m in "${modes[@]}"; do grep -aq "^   serieswk: " "$OUT/serieswk.sh.$m.log" || { showred "$OUT/serieswk.sh.$m.log" 30; bad=1; }; done
  [[ $bad == 0 ]] || fail "tests/serieswk"
  if grep -aq "NO SUMMARY\|STOPPED" "$OUT/serieswk.sh.log"; then fail "tests/serieswk: a run was stopped"; fi
  need "$OUT/serieswk.sh.log" 'SILENT 0 HIDDEN 0 RETRY 0 EMPTY 0 STUCK 0 SLOW 0 OTHER [0-9]+' $((7 * $(echo $seeds | wc -w))) "serieswk (7 modes, every seed)"
}

suite_seriesen() {
  step "seriesen: the server ends the session inside a series that is led out; then err(), finish(), skip(), another series: no call may turn for ever"
  build seriesen
  PGPORT=5478 tests/pg.sh tests/seriesen.sh "$OUT/seriesen/seriesen" > "$OUT/seriesen.sh.log" 2>&1 || { showred "$OUT/seriesen.sh.log" 40; fail "tests/seriesen"; }
  grep "^   seriesen" "$OUT/seriesen.sh.log"
  need "$OUT/seriesen.sh.log" '^   seriesen: [0-9]+ sequences, 0 never returned, 0 ended by the wall' 1 "seriesen"
}

suite_seriesnn() {
  step "seriesnn: a FATAL inside a series that transaction() ends, [ROLLBACK, CALL p()] with a CALL or a DO that commits and whose session ends: the rows kept must not hide behind mayHaveRun false"
  build seriesnn
  PGPORT=5479 tests/pg.sh tests/seriesnn.sh "$OUT/seriesnn/seriesnn" > "$OUT/seriesnn.sh.log" 2>&1 || { showred "$OUT/seriesnn.sh.log" 40; fail "tests/seriesnn"; }
  grep "^   seriesnn" "$OUT/seriesnn.sh.log"
  need "$OUT/seriesnn.sh.log" '^   seriesnn: 336 cases, HIDDEN 0' 1 "seriesnn"
}

suite_seriessw() {
  step "seriessw: a failure of the client's and one of the server's in the same statement of a batch or script: finish() must not say true when the server undid the batch, and the server's error must be shown"
  build seriessw
  PGPORT=5480 tests/pg.sh tests/seriessw.sh "$OUT/seriessw/seriessw" > "$OUT/seriessw.sh.log" 2>&1 || { showred "$OUT/seriessw.sh.log" 40; fail "tests/seriessw"; }
  grep "^   seriessw" "$OUT/seriessw.sh.log"
  need "$OUT/seriessw.sh.log" '^   seriessw: [0-9]+ cases, 0 TRUE BUT NOTHING KEPT, EMPTY or HIDDEN' 1 "seriessw"
}

suite_seriesbf() {
  step "seriesbf: the connection is USED after the BEGIN of begin() failed: an INSERT and commit() in front of a batch, a pipeline, a script and a single call: the block stays failed, nothing is kept"
  build seriesbf
  PGPORT=5481 tests/pg.sh tests/seriesbf.sh "$OUT/seriesbf/seriesbf" > "$OUT/seriesbf.sh.log" 2>&1 || { showred "$OUT/seriesbf.sh.log" 40; fail "tests/seriesbf"; }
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
  [[ $r == 0 ]] || { showred "$OUT/seriesd2.sh.log" 80; fail "tests/seriesd2"; }
  grep "^   seriesd2" "$OUT/seriesd2.sh.log"
  need "$OUT/seriesd2.sh.log" 'HIDDEN 0 BAD 0 UNUSABLE 0' 8 "seriesd2 (phases 5 and 6, 8 lines)"
}

suite_seriesfp() {
  step "seriesfp: the server's error of a pipeline statement, then the end of the connection with or without a FATAL, before or after its ReadyForQuery; a later statement is kept"
  build seriesfp
  PGPORT=5483 tests/pg.sh tests/seriesfp.sh "$OUT/seriesfp/seriesfp" > "$OUT/seriesfp.sh.log" 2>&1 || { showred "$OUT/seriesfp.sh.log" 40; fail "tests/seriesfp"; }
  grep "^   seriesfp" "$OUT/seriesfp.sh.log"
  need "$OUT/seriesfp.sh.log" 'seriesfp: [0-9]+ cases, HIDDEN 0, EMPTY 0' 1 "seriesfp"
}

suite_serieshp() {
  step "serieshp: a failure of the client's at place i and one of the server's at place j, every order, seen and unseen: what is handed out against what was kept"
  build serieshp
  PGPORT=5484 tests/pg.sh tests/serieshp.sh "$OUT/serieshp/serieshp" > "$OUT/serieshp.sh.log" 2>&1 || { showred "$OUT/serieshp.sh.log" 40; fail "tests/serieshp"; }
  grep "^   serieshp" "$OUT/serieshp.sh.log"
  need "$OUT/serieshp.sh.log" 'serieshp: [0-9]+ cases, 0 tagged' 1 "serieshp"
}

suite_seriess1() {
  step "seriess1: a handle that sent work and whose copy took over says mayHaveRun true; a handle with nothing open says false"
  build seriess1
  PGPORT=5485 tests/pg.sh tests/seriess1.sh "$OUT/seriess1/seriess1" > "$OUT/seriess1.sh.log" 2>&1 || { showred "$OUT/seriess1.sh.log" 40; fail "tests/seriess1"; }
  grep "^   seriess1" "$OUT/seriess1.sh.log"
  need "$OUT/seriess1.sh.log" '^   seriess1: kind' 9 "seriess1 (9 cases)"
}

suite_seriesrf() {
  step "seriesrf: a start refused for an unseen failure that is only a counter (a getter), setTimeout(0) or the server's: finish(), nextResult(), endResult() never false with ok() true and an empty err()"
  build seriesrf
  PGPORT=5486 tests/pg.sh tests/seriesrf.sh "$OUT/seriesrf/seriesrf" > "$OUT/seriesrf.sh.log" 2>&1 || { showred "$OUT/seriesrf.sh.log" 40; fail "tests/seriesrf"; }
  grep "^   seriesrf" "$OUT/seriesrf.sh.log"
  need "$OUT/seriesrf.sh.log" '^   seriesrf: 27 cases ok, 0 EMPTY' 1 "seriesrf"
}

suite_seriesrb() {
  step "seriesrb: after err() and rollback() true the connection takes the next call: a pipeline whose first statement fails, in a block and outside one, one and two failing statements"
  build seriesrb
  PGPORT=5487 tests/pg.sh tests/seriesrb.sh "$OUT/seriesrb/seriesrb" > "$OUT/seriesrb.sh.log" 2>&1 || { showred "$OUT/seriesrb.sh.log" 40; fail "tests/seriesrb"; }
  grep "^   seriesrb" "$OUT/seriesrb.sh.log"
  need "$OUT/seriesrb.sh.log" '^   seriesrb: 14 cases, 0 wrong' 1 "seriesrb"
}

suite_seriesal() {
  step "seriesal: alive() on a connection whose session ended, finish() after transaction() returned false, a lost ROLLBACK after an old series: what it prints against the lines that were read"
  build seriesal
  PGPORT=5488 tests/pg.sh tests/seriesal.sh "$OUT/seriesal/seriesal" > "$OUT/seriesal.sh.log" 2>&1 || { showred "$OUT/seriesal.sh.log" 40; fail "tests/seriesal"; }
  grep "^   seriesal" "$OUT/seriesal.sh.log"
  need "$OUT/seriesal.sh.log" '^   seriesal: 8 lines, all as expected' 1 "seriesal"
}

suite_seriesidle() {
  step "seriesidle: a call without a time limit that waits for the server for seconds ends well, as a query, a batch, a pipeline and a script, and never by the wall (a healthy connection cannot reach it)"
  build seriesidle
  PGPORT=5489 tests/pg.sh tests/seriesidle.sh "$OUT/seriesidle/seriesidle" > "$OUT/seriesidle.sh.log" 2>&1 || { showred "$OUT/seriesidle.sh.log" 40; fail "tests/seriesidle"; }
  grep "^   seriesidle" "$OUT/seriesidle.sh.log"
  need "$OUT/seriesidle.sh.log" '^   seriesidle: idle: 0 wrong' 1 "seriesidle"
}

suite_seriesidlew() {
  step "seriesidlew: seriesidle in the build in which every wait returns at once (only for builds with a planted defect): every call without a limit must END BY THE WALL, quickly"
  build seriesidle
  IDLE_WALL=1 PGPORT=5489 tests/pg.sh tests/seriesidle.sh "$OUT/seriesidle/seriesidle" > "$OUT/seriesidlew.sh.log" 2>&1 || { showred "$OUT/seriesidlew.sh.log" 40; fail "tests/seriesidlew"; }
  grep "^   seriesidle" "$OUT/seriesidlew.sh.log"
  need "$OUT/seriesidlew.sh.log" '^   seriesidle: idle: 0 wrong' 1 "seriesidlew"
}

suite_serieslate() {
  step "serieslate: the server's error behind a failure of the client's is not dropped: in the same statement it takes the place with the client's hint, in a later statement finish() says it"
  build serieslate
  PGPORT=5491 tests/pg.sh tests/serieslate.sh "$OUT/serieslate/serieslate" > "$OUT/serieslate.sh.log" 2>&1 || { showred "$OUT/serieslate.sh.log" 40; fail "tests/serieslate"; }
  grep "^   serieslate" "$OUT/serieslate.sh.log"
  need "$OUT/serieslate.sh.log" '^   serieslate: late: 0 wrong' 1 "serieslate"
}

suite_serieseight() {
  step "serieseight: directed cases (parts A, A2, B, C1, C2 and n8), un-narrowed: the lines against the ones that I read"
  build serieseight
  build seriesn8
  PGPORT=5492 tests/pg.sh tests/serieseight.sh "$OUT/serieseight/serieseight" "$OUT/seriesn8/seriesn8" > "$OUT/serieseight.sh.log" 2>&1 || { showred "$OUT/serieseight.sh.log" 40; fail "tests/serieseight"; }
  grep "^   series" "$OUT/serieseight.sh.log"
  need "$OUT/serieseight.sh.log" 'all as expected' 2 "serieseight (e8 and n8)"
}

suite_seriesbuf() {
  step "seriesbuf: endResult() does not wait for a statement behind the result when the end of the result is in the buffer; a time limit that would run out in such a wait loses nothing"
  build seriesbuf
  PGPORT=5493 tests/pg.sh tests/seriesbuf.sh "$OUT/seriesbuf/seriesbuf" > "$OUT/seriesbuf.sh.log" 2>&1 || { showred "$OUT/seriesbuf.sh.log" 40; fail "tests/seriesbuf"; }
  grep "^   seriesbuf" "$OUT/seriesbuf.sh.log"
  need "$OUT/seriesbuf.sh.log" '^   seriesbuf: buf: 0 wrong' 1 "seriesbuf"
}

suite_seriesnine() {
  step "seriesnine: what a series still owes is said by every call that starts something, the reason of a getter is kept, dropping a result does not wait for the next statement )"
  build seriesnine
  PGPORT=5494 tests/pg.sh tests/seriesnine.sh "$OUT/seriesnine/seriesnine" > "$OUT/seriesnine.sh.log" 2>&1 || { showred "$OUT/seriesnine.sh.log" 40; fail "tests/seriesnine"; }
  grep "^   seriesnine" "$OUT/seriesnine.sh.log"
  need "$OUT/seriesnine.sh.log" '^   seriesnine: 30 cases, 0 wrong' 1 "seriesnine"
}

suite_serieswall() {
  step "serieswall: serieswk on a copy of the package with the wall at 20,000,000 turns: a loop that spins without progress is SLOW on a quiet machine"
  local rounds=100 seeds="1"
  [[ $full == 1 ]] && { rounds=300; seeds="1 5 6 7 9"; }
  bash tests/serieswall.sh $rounds $seeds > "$OUT/serieswall.sh.log" 2>&1 || { showred "$OUT/serieswall.sh.log" 40; fail "tests/serieswall"; }
  grep "^   serieswall" "$OUT/serieswall.sh.log" | tail -1
  need "$OUT/serieswall.sh.log" '^   serieswall: .* no loop spins' 1 "serieswall"
}

suite_seriesf1() {
  step "seriesf1: un-narrowed: a pipeline or batch whose large rest waits, the session ends (a FATAL, a COPY the client refuses), every exit: none takes 1 s (the run with the raised wall is serieswall)"
  build seriesf1
  PGPORT=5496 tests/pg.sh tests/seriesf1.sh "$OUT/seriesf1/seriesf1" > "$OUT/seriesf1.sh.log" 2>&1 || { showred "$OUT/seriesf1.sh.log" 40; fail "tests/seriesf1"; }
  grep "^   seriesf1" "$OUT/seriesf1.sh.log"
  need "$OUT/seriesf1.sh.log" 'seriesf1: 35 cases, 0 calls of 1 s or more' 1 "seriesf1"
}

suite_serieslow() {
  step "serieslow: an ErrorResponse read without its ReadyForQuery, then the end of the session (a FATAL of its own): the loss belongs to the next statement"
  build serieslow
  PGPORT=5495 tests/pg.sh tests/serieslow.sh "$OUT/serieslow/serieslow" > "$OUT/serieslow.sh.log" 2>&1 || { showred "$OUT/serieslow.sh.log" 40; fail "tests/serieslow"; }
  grep "^   serieslow" "$OUT/serieslow.sh.log"
  need "$OUT/serieslow.sh.log" 'serieslow: 8 cases, as expected' 1 "serieslow"
}

suite_seriesw1() {
  step "seriesw1: the ways into a loop on the phase LOSS (a COPY, a row longer than maxMessage, a client_encoding, a FATAL) with a large rest behind, every exit: none takes 1 s"
  build seriesw1
  PGPORT=5498 tests/pg.sh tests/seriesw1.sh "$OUT/seriesw1/seriesw1" > "$OUT/seriesw1.sh.log" 2>&1 || { showred "$OUT/seriesw1.sh.log" 40; fail "tests/seriesw1"; }
  grep "^   seriesw1" "$OUT/seriesw1.sh.log"
  need "$OUT/seriesw1.sh.log" 'seriesw1: 40 cases, 0 calls of 1 s or more' 1 "seriesw1"
}

suite_seriespieces() {
  step "seriespieces: a batch and a pipeline of 128 and of 1,000 statements through a proxy with 5 ms of delay: the Flush messages and the turns counted (a new piece only when it is worth a send, and a window that a real network can use)"
  build seriespieces
  PGPORT=5510 tests/pg.sh tests/seriespieces.sh "$OUT/seriespieces/seriespieces" > "$OUT/seriespieces.sh.log" 2>&1 || { showred "$OUT/seriespieces.sh.log" 40; fail "tests/seriespieces"; }
  grep "^   seriespieces" "$OUT/seriespieces.sh.log" | tail -8
  need "$OUT/seriespieces.sh.log" 'seriespieces: 4 connections counted; all within bounds' 1 "seriespieces"
}

# The suites that cut, kill and walk, repeated with the window of 56 statements that they were written for (tests/seriessmall.sh); each in the lane of the suites it repeats.
smallsuite() { # GROUP WHAT
  local g=$1 what=$2
  step "small$g: $what, with QUEUE = 64 (a window of 56 statements) in a copy of the package, and the sizes that the large window made larger given back"
  local arg=""
  [[ $full == 1 ]] && arg=full
  bash tests/seriessmall.sh $g $arg > "$OUT/small$g.sh.log" 2>&1 || { showred "$OUT/small$g.sh.log" 60; fail "tests/seriessmall $g"; }
  grep "^   seriessmall" "$OUT/small$g.sh.log" | tail -${SMALL_SHOW:-12}
  need "$OUT/small$g.sh.log" "seriessmall $g: window of 56 statements: all green" 1 "small$g"
}
suite_smallkill() { smallsuite kill "serieskill (kind 7: the batch of 60 in two pieces, counted at the proxy) and seriestx (a batch led out after its first pieces)"; }
suite_smallmodel() { smallsuite model "seriesmodel (series of up to 90 statements), seriesrq, seriesrest (a rest that waits behind a piece) and notices (series of 1,100 statements with a notice each) and cancelser (the time limit strikes a series)"; }
suite_smallkept() { smallsuite kept "serieskept (the cases over the window)"; }
suite_smallk2() { smallsuite k2 "seriesk2 (1 to 166 statements)"; }
suite_smallwk() { smallsuite wk "serieswk (random walks, every mode) and seriesdc (a failure with a window of statements behind it)"; }

suite_seriesfail() {
  step "seriesfail: a pipeline of 20,000 statements that all fail against 20,000 that all work: the CPU of the client, as a ratio (a failure must not walk the statements that are out)"
  build seriesfail
  PGPORT=5511 tests/pg.sh tests/seriesfail.sh "$OUT/seriesfail/seriesfail" > "$OUT/seriesfail.sh.log" 2>&1 || { showred "$OUT/seriesfail.sh.log" 40; fail "tests/seriesfail"; }
  grep "^   seriesfail" "$OUT/seriesfail.sh.log"
  need "$OUT/seriesfail.sh.log" 'seriesfail: client CPU of 20,000 statements: .* the failures cost [0-9.]+ times' 1 "seriesfail"
  need "$OUT/seriesfail.sh.log" 'seriesfail: fail: 20000 results, 0 failed' 1 "seriesfail (the working pipeline)"
  need "$OUT/seriesfail.sh.log" 'seriesfail: fail: 20000 results, 20000 failed' 1 "seriesfail (the failing pipeline)"
}

suite_cancelkey() {
  step "cancelkey: the process and the key of BackendKeyData are kept at the login (the program reads what is internal, in a copy of the package)"
  PGPORT=5512 tests/pg.sh tests/cancelkey.sh > "$OUT/cancelkey.log" 2>&1 || { showred "$OUT/cancelkey.log" 30; fail "tests/cancelkey"; }
  grep "^cancelkey" "$OUT/cancelkey.log" | sed 's/^/   /'
  need "$OUT/cancelkey.log" '^cancelkey: the process of the connection is [0-9]+, the server says [0-9]+: same' 1 "cancelkey (the process)"
  need "$OUT/cancelkey.log" '^cancelkey: the key of both connections was read: yes' 1 "cancelkey (the key)"
  need "$OUT/cancelkey.log" '^cancelkey: two connections, two processes: yes' 1 "cancelkey (two processes)"
  need "$OUT/cancelkey.log" '^cancelkey: after close\(\) no key is kept: yes' 1 "cancelkey (the key is gone after close)"
  need "$OUT/cancelkey.log" '^cancelkey block: .*: ok$' 4 "cancelkey (a block closed behind a cancel)"
  need "$OUT/cancelkey.log" '^cancelkey: a server that says process 77 and key 0x89ABCDEF: both kept, the key not taken for the process: yes' 1 "cancelkey (the key itself)"
}

suite_listen() {
  step "listen: the quoting of 100 odd names, the room of 1 MiB and the number of the dropped, the order of notification(ms), the wake, a copy, 300 notifications while every other kind of call is made, and the scripted cases (refused is not sent, notifications with a 57014, the wait is no flight)"
  build listen
  PGPORT=5521 tests/pg.sh tests/listen.sh "$OUT/listen/listen" > "$OUT/listen.sh.log" 2>&1 || { showred "$OUT/listen.sh.log" 60; fail "tests/listen"; }
  grep "^   listen\|^   \[" "$OUT/listen.sh.log"
  need "$OUT/listen.sh.log" '^   listen: .*: ok$' 15 "listen (the real server)"
  need "$OUT/listen.sh.log" '^   \[[A-Za-z0-9]+\] listen script [a-z0-9]+: .*: ok$' 10 "listen (the scripted cases)"
}

suite_notsleak() {
  step "notsleak: 200,000 notifications with one always left behind: the queue does not grow for good, and what is given out is in order"
  PGPORT=5522 tests/pg.sh tests/notsleak.sh > "$OUT/notsleak.sh.log" 2>&1 || { showred "$OUT/notsleak.sh.log" 40; fail "tests/notsleak"; }
  grep "^   notsleak" "$OUT/notsleak.sh.log"
  need "$OUT/notsleak.sh.log" '^   notsleak(: | hold: | discard: | lossless: ).*: ok$' 4 "notsleak"
}

suite_cancelkill() {
  step "cancelkill: a call that the limit strikes with both connections cut or reset: the CancelRequest cut after every N bytes, reset, late, held; the first connection cut after every K bytes of the answer ($([[ $full == 1 ]] && echo every || echo every third) K); five kinds of call, judged against the table"
  build cancelkill
  CANCELKILL_FULL=$full PGPORT=5523 tests/pg.sh tests/cancelkill.sh "$OUT/cancelkill/cancelkill" > "$OUT/cancelkill.sh.log" 2>&1 || { showred "$OUT/cancelkill.sh.log" 40; fail "tests/cancelkill"; }
  grep "^   cancelkill" "$OUT/cancelkill.sh.log"
  need "$OUT/cancelkill.sh.log" '^   cancelkill: [0-9]+ cases;' 1 "cancelkill"
}

suite_cancelmodel() {
  step "cancelmodel: random programs over the time limit, the handle of another task and LISTEN (limits, handles of other tasks, blocks, transaction(), batches, pipelines, scripts, notifications, copies, notices, the cache), judged against the table by a second connection ($([[ $full == 1 ]] && echo '48 seeds of 150 rounds' || echo 'twelve seeds of 120 rounds'))"
  build cancelmodel
  CANCELMODEL_FULL=$full PGPORT=5524 tests/pg.sh tests/cancelmodel.sh "$OUT/cancelmodel/cancelmodel" > "$OUT/cancelmodel.sh.log" 2>&1 || { showred "$OUT/cancelmodel.sh.log" 40; fail "tests/cancelmodel"; }
  grep "^   cancelmodel" "$OUT/cancelmodel.sh.log"
  need "$OUT/cancelmodel.sh.log" '^   cancelmodel: [0-9]+ of [0-9]+ seeds ok' 1 "cancelmodel"
}

suite_notices() {
  step "notices: the newest 64 notices are kept (each message cut at 8 KiB at a character, the oldest dropped and counted), between rows, in a batch and a pipeline, in a flood, while logging in, and with a rest that waits"
  build notices
  PGPORT=5513 tests/pg.sh tests/notices.sh "$OUT/notices/notices" > "$OUT/notices.sh.log" 2>&1 || { showred "$OUT/notices.sh.log" 40; fail "tests/notices"; }
  grep "^   notices" "$OUT/notices.sh.log"
  need "$OUT/notices.sh.log" '^   notices: .*: ok$' 12 "notices"
  PGPORT=5514 tests/pg.sh tests/notices.sh "$OUT/notices/notices" shapes > "$OUT/notices.shapes.sh.log" 2>&1 || { showred "$OUT/notices.shapes.sh.log" 40; fail "tests/notices shapes"; }
  grep "^   notices" "$OUT/notices.shapes.sh.log"
  need "$OUT/notices.shapes.sh.log" '^   notices shape: .*: ok$' 8 "notices (the shapes)"
}

suite_cancel() {
  step "cancel: the time limit strikes a single flight: a cancel on a connection of its own, the data and the failure agree, the next query is right, the descriptors are closed"
  build cancel
  PGLISTEN=127.0.0.1,::1 PGPORT=5515 tests/pg.sh tests/cancel.sh "$OUT/cancel/cancel" > "$OUT/cancel.sh.log" 2>&1 || { showred "$OUT/cancel.sh.log" 60; fail "tests/cancel"; }
  grep "^   cancel" "$OUT/cancel.sh.log"
  need "$OUT/cancel.sh.log" '^   cancel: .*: ok$' 9 "cancel (the real server, the strikes)"
  need "$OUT/cancel.sh.log" '^   cancel v6: ' 1 "cancel (over ::1)"
  grep -a "^   cancel v6: NOT TESTED" "$OUT/cancel.sh.log" || true
  need "$OUT/cancel.sh.log" '^   cancel dealloc: .*: ok$' 12 "cancel (a script that deallocates and then fails: every entry is forgotten)"
  need "$OUT/cancel.sh.log" '^   cancel dc: .*: ok$' 8 "cancel (a DISCARD ALL stopped half way: every entry is forgotten)"
  need "$OUT/cancel.sh.log" '^   cancel tx: .*: ok$' 3 "cancel (a statement struck in a block, transaction())"
  need "$OUT/cancel.sh.log" '^   cancel script [A-Za-z0-9]+: .*: ok$' 26 "cancel (the scripted cases)"
  need "$OUT/cancel.sh.log" '^   cancel rows \[[a-z]*\]: 40 of 40 lines ok' 2 "cancel (results around the limit)"
  need "$OUT/cancel.sh.log" '^   cancel pooled [a-z]+: .*: ok$' 2 "cancel (behind PgBouncer)"
}

suite_canceller() {
  step "canceller: the handle with which another task cancels the running call: nothing running or a session that is over: nothing is sent; a request under way holds the next call back; one given up closes the connection; the race (the race is its own suite)"
  build canceller
  PGPORT=5516 tests/pg.sh tests/canceller.sh "$OUT/canceller/canceller" > "$OUT/canceller.sh.log" 2>&1 || { showred "$OUT/canceller.sh.log" 60; fail "tests/canceller"; }
  grep "^   canceller" "$OUT/canceller.sh.log"
  need "$OUT/canceller.sh.log" '^   canceller [a-z]+: .*: ok$' 13 "canceller (the scripted cases)"
  need "$OUT/canceller.sh.log" '^   canceller real: .*: ok$' 9 "canceller (the real server)"
  need "$OUT/canceller.sh.log" '^   canceller ghost: .*: ok$' 1 "canceller (the socket of a copy closed by transaction())"
  need "$OUT/canceller.sh.log" '^   canceller stale (true|false): .*: ok$' 2 "canceller (a stale copy)"
}

suite_cancelser() {
  step "cancelser: the time limit strikes a batch, a pipeline or a script: one cancel, the connection stays only where it can, the 57014 of the first unanswered statement is a Timeout, no result that came is lost in silence, kept and ended against a second connection"
  build cancelser
  PGPORT=5517 tests/pg.sh tests/cancelser.sh "$OUT/cancelser/cancelser" > "$OUT/cancelser.sh.log" 2>&1 || { showred "$OUT/cancelser.sh.log" 60; fail "tests/cancelser"; }
  grep "^   cancelser" "$OUT/cancelser.sh.log"
  need "$OUT/cancelser.sh.log" '^   cancelser: .*: ok$' 5 "cancelser (the real server)"
  need "$OUT/cancelser.sh.log" '^   cancelser later [a-z]+: .*: ok$' 2 "cancelser (our cancel at a later statement: sleep, standby)"
  need "$OUT/cancelser.sh.log" '^   cancelser twice.*: ok$' 1 "cancelser (two struck series one after the other)"
  need "$OUT/cancelser.sh.log" '^   cancelser standby [a-z ]+: .*: ok$' 4 "cancelser (a standby that never comes)"
  need "$OUT/cancelser.sh.log" '^   cancelser rows [0-9]+ [a-z]+: .*: ok$' 6 "cancelser (results around the limit)"
  need "$OUT/cancelser.sh.log" '^   cancelser model seed [0-9]+: .*: ok$' 4 "cancelser (the model)"
  need "$OUT/cancelser.sh.log" '^   cancelser script [a-z0-9]+: .*: ok$' 24 "cancelser (the scripted cases)"
}

suite_cancelrace() {
  step "cancelrace: 3,000 rounds of a request of the handle and a statement right behind: direct and behind PgBouncer; a hit is a statement cancelled while no request with its number was sent (no clock, no margin, no allowance)"
  PGPORT=5519 tests/pg.sh tests/cancelrace.sh > "$OUT/cancelrace.sh.log" 2>&1 || { showred "$OUT/cancelrace.sh.log" 40; fail "tests/cancelrace"; }
  grep "^   cancelrace" "$OUT/cancelrace.sh.log"
  need "$OUT/cancelrace.sh.log" '^   cancelrace \([a-z]+, in a transaction: [01]\): 8 of 8 clients ok, .* B hit by a request that was not for it 0 times' 5 "cancelrace"
}

suite_cancelgap() {
  step "cancelgap: a delay of 4 ms planted in PgCancel.cancel between the look at the running call and the count: a request that was entered before B was called never cancels B"
  PGPORT=5518 tests/pg.sh tests/cancelgap.sh > "$OUT/cancelgap.sh.log" 2>&1 || { showred "$OUT/cancelgap.sh.log" 40; fail "tests/cancelgap"; }
  grep "^   cancelrace" "$OUT/cancelgap.sh.log"
  need "$OUT/cancelgap.sh.log" '^   cancelrace \(gap, in a transaction: 0\): 4 of 4 clients ok, .* B hit by a request that was not for it 0 times' 1 "cancelgap"
}

suite_sendgap() {
  step "sendgap: a delay planted between the send and the first look: from the moment bytes of a call leave, the clock runs (a single statement, a series, lateA and lateB, in both forms); without the repair every check is red"
  PGPORT=5520 tests/pg.sh tests/sendgap.sh > "$OUT/sendgap.sh.log" 2>&1 || { showred "$OUT/sendgap.sh.log" 40; fail "tests/sendgap"; }
  grep "^   \[" "$OUT/sendgap.sh.log"
  need "$OUT/sendgap.sh.log" '^   \[(sync|suspended)\] sendgap (flight|series): .*: ok$' 4 "sendgap (the spent time)"
  need "$OUT/sendgap.sh.log" '^   sendgap \[(sync|suspended)\] late[AB]: the server saw 5 queries$' 4 "sendgap (lateA and lateB)"
  PGPORT=5521 tests/pg.sh tests/sendgap.sh nofix > "$OUT/sendgap.nofix.log" 2>&1 || { showred "$OUT/sendgap.nofix.log" 40; fail "tests/sendgap nofix: the checks must be red without the repair"; }
  grep "^   sendgap nofix" "$OUT/sendgap.nofix.log"
  need "$OUT/sendgap.nofix.log" '^   sendgap nofix: [6-8] checks are red' 1 "sendgap nofix (red without the repair)"
}

suite_seriesmem() {
  step "seriesmem: 100,000 statements in one batch on a heap of 8 MiB"
  build seriesmem
  PGPORT=5449 tests/pg.sh tests/seriesmem.sh "$OUT/seriesmem/seriesmem" > "$OUT/seriesmem.log" 2>&1 || { showred "$OUT/seriesmem.log" 60; fail "tests/seriesmem"; }
  grep "^   seriesmem" "$OUT/seriesmem.log"
  need "$OUT/seriesmem.log" '^   seriesmem: 1 checks, 0 wrong' 1 "seriesmem"
  need "$OUT/seriesmem.log" '^   seriesmem held way [0-4]: 12 checks, 0 wrong' 5 "seriesmem held (no connection keeps what a large statement needed, after any way out of the series)"
}

suite_seriesx() {
  step "seriesx: sizes up to 100,000, large answers and parameters, a program that stops reading, a failing batch of many pieces, a silent server"
  build seriesx
  PGPORT=5442 tests/pg.sh tests/seriesx.sh "$OUT/seriesx/seriesx" > "$OUT/seriesx.log" 2>&1 || { showred "$OUT/seriesx.log" 60; fail "tests/seriesx"; }
  grep "^   seriesx" "$OUT/seriesx.log"
  need "$OUT/seriesx.log" '^   seriesx [a-z0-9 -]+: [0-9]+ checks, 0 wrong' 20 "seriesx"
}

suite_serieskill() {
  step "serieskill: mayHaveRun of batch, pipeline and script against the table (cut after every byte, both ways, the server killed)"
  build serieskill
  PGPORT=5448 CUT_PORT=6120 tests/pg.sh tests/serieskill.sh "$OUT/serieskill/serieskill" > "$OUT/serieskill.log" 2>&1 || { showred "$OUT/serieskill.log" 60; fail "tests/serieskill"; }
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
  PGPORT=5444 tests/pg.sh tests/seriestx.sh "$OUT/seriestx/seriestx" > "$OUT/seriestx.log" 2>&1 || { showred "$OUT/seriestx.log" 60; fail "tests/seriestx"; }
  grep "^   seriestx" "$OUT/seriestx.log"
  need "$OUT/seriestx.log" '^   seriestx (ways: 48|rulings: 8) checks, 0 wrong' $(echo ${TX_MODES:-ways rulings} | wc -w) "seriestx"
}

suite_seriesrev() {
  step "seriesrev: programs of the series suites (sr: a series and transaction(), sizes of unread answers; ct: cuts inside transactions)"
  build seriessr & build seriesct & wait
  PGPORT=5445 tests/pg.sh tests/seriessr.sh "$OUT/seriessr/seriessr" > "$OUT/seriessr.log" 2>&1 || { showred "$OUT/seriessr.log" 60; fail "tests/seriessr"; }
  grep "^   seriessr" "$OUT/seriessr.log"
  PGPORT=5446 tests/pg.sh tests/seriesct.sh "$OUT/seriesct/seriesct" > "$OUT/seriesct.log" 2>&1 || { showred "$OUT/seriesct.log" 60; fail "tests/seriesct"; }
  grep "^   seriesct" "$OUT/seriesct.log"
  need "$OUT/seriessr.log" '^   seriessr: 28 checks, 0 wrong' 1 "seriessr"
  need "$OUT/seriesct.log" '^   seriesct kind [0-3]: 149 cuts, [1-9][0-9]* lost, .*wrong 0, place wrong 0' 4 "seriesct"
}

suite_seriesrq() {
  step "seriesrq: a long first answer while 59 requests of 30 KB (hold) or 2,000 of 4 KB (the others) go out (count, hold, burst, mute)"
  build seriesrq
  tests/seriesrq.sh "$OUT/seriesrq/seriesrq" > "$OUT/seriesrq.log" 2>&1 || { showred "$OUT/seriesrq.log" 60; fail "tests/seriesrq"; }
  grep "^   seriesrq" "$OUT/seriesrq.log"
  need "$OUT/seriesrq.log" '^   seriesrq (count|hold|burst|mute) batch [01]: ' 10 "seriesrq"
  need "$OUT/seriesrq.log" '^   seriesrq hold batch [01]: 20 of 20 runs ended well' 4 "seriesrq hold"
}

suite_seriescache() {
  step "seriescache: the statement cache inside a series, judged by the messages sent (a scripted server prints them)"
  build seriescache
  tests/seriescache.sh "$OUT/seriescache/seriescache" > "$OUT/seriescache.log" 2>&1 || { showred "$OUT/seriescache.log" 60; fail "tests/seriescache"; }
  grep "^   seriescache" "$OUT/seriescache.log"
  need "$OUT/seriescache.log" '^   seriescache: 8 sections, 0 wrong' 1 "seriescache"
}

suite_seriesend() {
  step "seriesend: how a series ends (rollback() and the end of transaction(), finish() and unseen failures, timeoutOnce())"
  build seriesend
  PGPORT=5455 tests/pg.sh tests/seriesend.sh "$OUT/seriesend/seriesend" > "$OUT/seriesend.log" 2>&1 || { showred "$OUT/seriesend.log" 60; fail "tests/seriesend"; }
  grep "^   seriesend" "$OUT/seriesend.log"
  need "$OUT/seriesend.log" '^   seriesend: 24 checks, 0 wrong' 1 "seriesend"
}

suite_seriesst() {
  step "seriesst: a refused start after a good series, chains as text, prepared transactions behind comments, single calls after a led-out series)"
  build seriesst
  PGPORT=5457 tests/pg.sh tests/seriesst.sh "$OUT/seriesst/seriesst" > "$OUT/seriesst.log" 2>&1 || { showred "$OUT/seriesst.log" 60; fail "tests/seriesst"; }
  grep "^   seriesst" "$OUT/seriesst.log"
  need "$OUT/seriesst.log" '^   seriesst: 63 checks, 0 wrong' 1 "seriesst"
}

suite_seriesclaim() {
  step "seriesclaim: which series nextResult(), endResult() and finish() speak for (Busy, a refused start, any other call, twice)"
  build seriesclaim
  PGPORT=5458 tests/pg.sh tests/seriesclaim.sh "$OUT/seriesclaim/seriesclaim" > "$OUT/seriesclaim.log" 2>&1 || { showred "$OUT/seriesclaim.log" 60; fail "tests/seriesclaim"; }
  grep "^   seriesclaim" "$OUT/seriesclaim.log"
  need "$OUT/seriesclaim.log" '^   seriesclaim: 54 checks, 0 wrong' 1 "seriesclaim"
}

suite_seriesrest() {
  step "seriesrest: a series with a rest of a piece waiting (the time limit, a kill, skip(), finish(), rollback() and the end of transaction() while it waits)"
  build seriesrest
  PGPORT=5459 tests/pg.sh tests/seriesrest.sh "$OUT/seriesrest/seriesrest" > "$OUT/seriesrest.log" 2>&1 || { showred "$OUT/seriesrest.log" 60; fail "tests/seriesrest"; }
  grep "^   seriesrest" "$OUT/seriesrest.log"
  need "$OUT/seriesrest.log" '^   seriesrest ok (limit|kill|skip|finish|rollback|endtx) kind [12]: ' 12 "seriesrest"
}

suite_seriesuse() {
  step "seriesuse: what a refused call uses up: timeoutOnce() and uncached() are for the next call that starts something, whatever comes of it (11 calls x the reasons x 2 settings)"
  build seriesuse
  PGPORT=5463 tests/pg.sh tests/seriesuse.sh "$OUT/seriesuse/seriesuse" > "$OUT/seriesuse.log" 2>&1 || { showred "$OUT/seriesuse.log" 60; fail "tests/seriesuse"; }
  grep "^   seriesuse" "$OUT/seriesuse.log"
  need "$OUT/seriesuse.log" '^   seriesuse: 78 checks, 0 wrong' 1 "seriesuse"
}

suite_seriescnt2() {
  step "seriescnt2: a pipeline [BEGIN nonsense, INSERT, INSERT] cut after each byte"
  build seriescnt2
  PGPORT=5464 tests/pg.sh tests/seriescnt2.sh "$OUT/seriescnt2/seriescnt2" > "$OUT/seriescnt2.log" 2>&1 || { showred "$OUT/seriescnt2.log" 60; fail "tests/seriescnt2"; }
  grep "^   seriescnt2" "$OUT/seriescnt2.log"
  need "$OUT/seriescnt2.log" '^   seriescnt2 [cs] kind 2: [0-9]+ cuts, [1-9][0-9]* lost, [0-9]+ true, HIDDEN 0, TRUE 0' 2 "seriescnt2"
}

suite_serieskept() {
  step "serieskept: mayHaveRun by enumeration (every series of length 1 to 3 of eleven statements, three kinds, four contexts, six ways out, cuts behind each whole message), the oracle a second connection"
  build serieskept
  # --full takes every series of length 3, the default every 11th
  SK_ALL=$full PGPORT=5465 tests/pg.sh tests/serieskept.sh "$OUT/serieskept/serieskept" > "$OUT/serieskept.log" 2>&1 || { showred "$OUT/serieskept.log" 60; fail "tests/serieskept"; }
  grep "^   serieskept" "$OUT/serieskept.log"
  need "$OUT/serieskept.log" '^   serieskept (run|cut) kind [123]: [0-9]+ cases, HIDDEN 0, MISSING 0, needless [0-9]+ \(exact region 0\)' 6 "serieskept"
}

suite_seriesclose() {
  step "seriesclose: after a message that was cut no byte may follow (cx): close(), the time limit, rollback(), the end of transaction(), a single flight"
  build seriesclose
  PGPORT=5466 tests/seriesclose.sh "$OUT/seriesclose/seriesclose" > "$OUT/seriesclose.log" 2>&1 || { showred "$OUT/seriesclose.log" 60; fail "tests/seriesclose"; }
  grep "^   seriesclose" "$OUT/seriesclose.log" | tail -24
  need "$OUT/seriesclose.log" '^   seriesclose: [0-9]+ cases, 0 wrong' 1 "seriesclose"
}

suite_serieshg() {
  step "serieshg: a statement fails while the rest of a piece waits (as a matrix: position, size, kind, way out, loopback and slow socket)"
  build serieshg
  PGPORT=5467 tests/pg.sh tests/serieshg.sh "$OUT/serieshg/serieshg" > "$OUT/serieshg.log" 2>&1 || { showred "$OUT/serieshg.log" 60; fail "tests/serieshg"; }
  grep "^   serieshg" "$OUT/serieshg.log"
  need "$OUT/serieshg.log" '^   serieshg (loopback|slow) size [0-9]+ kind [12]: 28 cases, 0 wrong' 14 "serieshg"
}

suite_seriesnet() {
  step "seriesnet: a series over a socket that looks like a real network (segment size 536, a receive buffer of 4096): sends block, and the answers must be read meanwhile"
  build seriesrq
  tests/seriesnet.sh "$OUT/seriesrq/seriesrq" > "$OUT/seriesnet.log" 2>&1 || { showred "$OUT/seriesnet.log" 60; fail "tests/seriesnet"; }
  grep "^   seriesnet" "$OUT/seriesnet.log"
  need "$OUT/seriesnet.log" '^   seriesnet (hold|fatal|quiet|slowread|peak|big) batch [01]( rows [0-9]+)?: ' 14 "seriesnet"
}

suite_seriesrev2() {
  step "seriesrev2: programs of the series suites (a result cut in its rows, places and effects of cuts, single cases, unread rows, the cache in a mix), and seriesrq, seriescache and seriesend"
  build seriescut & build seriesplace & build seriesn3 & build seriesfr & build seriesmx & wait
  PGPORT=5451 tests/pg.sh tests/seriescut.sh "$OUT/seriescut/seriescut" > "$OUT/seriescut.log" 2>&1 || { showred "$OUT/seriescut.log" 60; fail "tests/seriescut"; }
  grep "^   seriescut" "$OUT/seriescut.log" 
  PGPORT=5452 tests/pg.sh tests/seriesplace.sh "$OUT/seriesplace/seriesplace" > "$OUT/seriesplace.log" 2>&1 || { showred "$OUT/seriesplace.log" 60; fail "tests/seriesplace"; }
  grep "^   seriesplace" "$OUT/seriesplace.log"
  PGPORT=5453 tests/pg.sh tests/seriesn3.sh "$OUT/seriesn3/seriesn3" > "$OUT/seriesn3.log" 2>&1 || { showred "$OUT/seriesn3.log" 60; fail "tests/seriesn3"; }
  grep "^   seriesn3" "$OUT/seriesn3.log"
  PGPORT=5454 tests/pg.sh tests/seriesfr.sh "$OUT/seriesfr/seriesfr" > "$OUT/seriesfr.log" 2>&1 || { showred "$OUT/seriesfr.log" 60; fail "tests/seriesfr"; }
  grep "^   seriesfr" "$OUT/seriesfr.log"
  PGPORT=5456 tests/pg.sh tests/seriesmx.sh "$OUT/seriesmx/seriesmx" > "$OUT/seriesmx.log" 2>&1 || { showred "$OUT/seriesmx.log" 60; fail "tests/seriesmx"; }
  grep "^   seriesmx" "$OUT/seriesmx.log"
  need "$OUT/seriescut.log" '^   seriescut cut kind [123] cache [01] shape [01]: [0-9]+ cases, [0-9]+ lost, partial [0-9]+, SHORT 0, SILENT 0, FIN 0, CONTROL ok, VACUOUS no' 10 "seriescut cut"
  need "$OUT/seriescut.log" '^   seriescut smallcut kind [123] cache [01] shape [01]: [0-9]+ cases, [0-9]+ lost, partial [0-9]+, SHORT 0, SILENT 0, FIN 0, CONTROL ok, VACUOUS no' 10 "seriescut smallcut"
  need "$OUT/seriescut.log" '^   seriescut slow kind [123] cache [01]: [0-9]+ cases, [0-9]+ lost, partial [0-9]+, SHORT 0, SILENT 0, FIN 0, VACUOUS no' 5 "seriescut slow (grace 2,000: a script and a batch are cancelled and kept, a pipeline is lost)"
  need "$OUT/seriescut.log" '^   seriescut slow0 kind [123] cache [01]: [0-9]+ cases, [0-9]+ lost, partial [0-9]+, SHORT 0, SILENT 0, FIN 0, VACUOUS no' 5 "seriescut slow0 (grace 0: every kind is lost)"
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
  tests/bytes.sh "$OUT/bytes/bytes" "$OUT" > "$OUT/bytes.log" 2>&1 || { showred "$OUT/bytes.log" 20; fail "tests/bytes"; }
  cat "$OUT/bytes.log"
  need "$OUT/bytes.log" '^   bytes \(cache [04]\): [0-9]+ calls ok, [0-9]{3} messages' 2 "bytes"
}

suite_seriesmodel() {
  step "seriesmodel: random batches and pipelines of random statements against a model, the cache off and on, in transaction() too"
  build seriesmodel
  PGPORT=5447 tests/pg.sh tests/seriesmodel.sh "$OUT/seriesmodel/seriesmodel" > "$OUT/seriesmodel.log" 2>&1 || { showred "$OUT/seriesmodel.log" 60; fail "tests/seriesmodel"; }
  grep "^   seriesmodel" "$OUT/seriesmodel.log"
  need "$OUT/seriesmodel.log" '^   seriesmodel cache [03] seed [1-5]: 120 series, 0 wrong, kinds picked [1-9][0-9]* [1-9][0-9]* [1-9][0-9]* [1-9][0-9]* [1-9][0-9]* [1-9][0-9]* [1-9][0-9]* [1-9][0-9]* [1-9][0-9]*,' 10 "seriesmodel"
  need "$OUT/seriesmodel.log" '^   seriesmodel cache [03] seed [1-5]: .* probes [1-9][0-9]* \(0 wrong\)' 10 "seriesmodel probes"
  need "$OUT/seriesmodel.log" '^   seriesmodel small socket cache 3 seed 1: 120 series, 0 wrong' 1 "seriesmodel small socket"
  need "$OUT/seriesmodel.log" '^   seriesmodel cache 3 seed [1-5]: .* hits [1-9][0-9]*, uncached [1-9]' 5 "seriesmodel hits"
}

suite_speed() {
  step "speed: batch and pipeline at depths 1, 16 and 128 against libpq in C and against pgbench, in pipeline mode (needs a quiet machine; not in the default lanes)"
  build speed --release
  PGPORT=5450 tests/pg.sh tests/speed.sh "$OUT/speed/speed" > "$OUT/speed.log" 2>&1 || { showred "$OUT/speed.log" 80; fail "tests/speed"; }
  grep "^   speed" "$OUT/speed.log" | grep -v " round "
}

suite_cachekill() {
  step "cachekill: mayHaveRun against the table with the statement cache on (statements and whole transactions cut after every byte)"
  BOUT=$OUT/ck
  build kill & build txkill & wait
  PGPORT=5440 CUT_PORT=6110 CPG_CACHE=2 tests/pg.sh tests/kill.sh "$BOUT/kill/kill" > "$OUT/cachekill.log" 2>&1 || { showred "$OUT/cachekill.log" 40; fail "tests/kill with the cache"; }
  grep -E "^   (tx)?kill" "$OUT/cachekill.log"
  BOUT=
}

suite_cachetx() {
  step "cachetx: the transaction suite (tx, gh, trand, cancels) with the statement cache on"
  BOUT=$OUT/ct
  build tx & build trand & build gh & wait
  PGPORT=5441 CPG_CACHE=3 tests/pg.sh tests/tx.sh "$BOUT/tx/tx" > "$OUT/cachetx.log" 2>&1 || { showred "$OUT/cachetx.log" 60; fail "tests/tx with the cache"; }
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
  PGPORT=5443 tests/pg.sh tests/pooler.sh "$OUT/pooler/pooler" > "$OUT/pooler.log" 2>&1 || { showred "$OUT/pooler.log" 60; fail "tests/pooler"; }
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
    || { grep -v '^ok ' "$OUT/faults.log"; fail "the faults suite"; }
  grep -E '^(ok|==)' "$OUT/faults.log" | grep -c '^== .*: ok' | sed 's/^/   modes ok: /'
  grep -E '^checks|^[0-9]+ checks' "$OUT/faults.log" | awk '{ n += $1 } END { print "   " n " checks" }'
}

suite_model() {
  step "model: random calls against a model of the state table and the data"
  build model
  PGPORT=5435 tests/pg.sh bash -c "source tests/limit.sh; for s in 1 2 3 4; do tmo 130 \"$OUT/model/model\" \$s 8000 || exit 1; done" > "$OUT/model.log" 2>&1 \
    || { grep -v "^seed" "$OUT/model.log"; fail "tests/model"; }
  echo "   $(grep -c '^seed' "$OUT/model.log") seeds, $(sed -n 's/^seed [0-9]*: \([0-9]*\) rows checked.*/\1/p' "$OUT/model.log" | awk '{ s += $1 } END { print s }') rows compared, 0 wrong"
}

suite_kill() {
  step "kill: mayHaveRun against the table, with the connection cut or the session killed"
  build kill & build txkill & wait
  PGPORT=5436 tests/pg.sh tests/kill.sh "$OUT/kill/kill" > "$OUT/kill.log" 2>&1 || { showred "$OUT/kill.log" 40; fail "tests/kill"; }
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

# the suites that start a pooler: PGBOUNCER, the program of that name on PATH unless set. Each says which version it was
poolver() { "${PGBOUNCER:-pgbouncer}" --version 2> /dev/null | sed -n '1s/^PgBouncer //p'; }
run_suite() {
  case $1 in cancel | cancelrace | copycut | copylists | listask | ranges | rangeplants | exchange | exchangeplants[12] | composites | compplants | compsend | compgate | compsendplants | copycomp | copycompplants | copyplants[123] | copytx | pool | poolcopy | poolplants[123] | pooler | serieswk | settings)
    [[ -n $(poolver) ]] || fail "$1 needs PgBouncer, and ${PGBOUNCER:-pgbouncer} does not run"
    echo "   $1 uses PgBouncer $(poolver)" ;;
  esac
  case $1 in
    a-*) ( export ASYNC=1; OUT=out/async; full=0; mkdir -p "$OUT"; run_suite "${1#a-}" ) ;;
    obligations | secrets | gate | copycut | copycalls | copyfake | copyout | copyrows | copyrules | copylists | copyask | loopend | listsend | listask | listgate | ranges | rangeplants | exchange | exchangeplants1 | exchangeplants2 | composites | compplants | compsend | compgate | compsendplants | copycomp | copycompplants | askplants | castloss | copymem | copytx | copyto | poolcopy | copyplants1 | copyplants2 | copyplants3 | restlist | onelean | pool | poolblocks | poolage | poolplants1 | poolplants2 | poolplants3 | bookplants1 | bookplants2 | parts | refused | live | tx | cache | series | seriesx | serieskill | seriestx | seriesrev | seriesrev2 | seriesrq | seriesnet | serieskept | seriesclose | serieshg | seriesuse | seriescnt2 | seriesrest | seriesst | seriesclaim | seriescache | seriesend | seriesmodel | seriesmem | seriesdc | seriesexits | serieswk | seriesd2 | seriesfp | serieshp | seriess1 | seriesrf | seriesrb | seriesal | seriesidle | seriesidlew | serieslate | serieseight | seriesbuf | seriesnine | serieswall | seriesf1 | serieslow | seriesw1 | seriespieces | seriesfail | cancelkey | notices | listen | notsleak | cancelkill | cancelmodel | cancel | canceller | cancelrace | cancelgap | sendgap | cancelser | smallkill | smallmodel | smallkept | smallk2 | smallwk | seriesen | seriesnn | seriessw | seriesbf | seriesk2 | seriesmc | seriesnu | serieskp | seriespb | speed | bytes | cachekill | cachetx | cachebench | pooler | getters | nullpar | typespar | typesuuid | typesarr | lists | listplants | typestime | typesnum | typeslearn | typesti | scrub | twins | susp | closeonce | settings | book | model | kill | rows | many | faults | bench) "suite_$1" ;;
    *) fail "no suite $1" ;;
  esac
}

# Lanes side by side. Each lane is a subshell with its output in a file of its own and its exit code kept: a lane that
# fails turns the run red, and its log is shown. Nothing a lane prints is lost or mixed with another's.
reds=""
LP=""
run_lanes() {
if [[ ${#lanes[@]} -gt 0 ]]; then
  pids=()
  i=0
  for l in "${lanes[@]}"; do
    i=$((i + 1))
    # a red suite does not end its lane: the suites behind it run, and the lane ends red with the list of the red ones (each keeps its logs). The suite runs in the background and is waited for: in `( .. ) || ..` bash
    # ignores `set -e` in all of it, and a suite that fails without a word of its own would be green
    ( reds=""; for s in $l; do ( run_suite "$s" ) & wait $! || reds="$reds $s"; done; if [[ -n $reds ]]; then echo "RED SUITES IN THE LANE:$reds"; exit 1; fi ) > "$OUT/lane.$LP$i.log" 2>&1 &
    pids+=($!)
  done
  red=0
  i=0
  for p in "${pids[@]}"; do
    i=$((i + 1))
    st=0
    wait "$p" || st=$?
    echo "== lane $i (${lanes[$((i - 1))]}): exit $st"
    cat "$OUT/lane.$LP$i.log"
    [[ $st == 0 ]] || red=1
  done
  [[ $red == 0 ]] || reds="$reds $(grep -h "^RED SUITES IN THE LANE" "$OUT"/lane.$LP*.log | sed 's/^[^:]*://' | tr '\n' ' ' || true)"
  [[ $red == 0 || -n $reds ]] || reds="(a lane that ended without a list)"
fi
}
run_lanes
for s in "${suites[@]}"; do ( run_suite "$s" ) & wait $! || reds="$reds $s"; done
if [[ $default == 1 && $full == 1 ]]; then lanes=("${ASYNC_LANES[@]}"); LP=a; run_lanes; fi
[[ -z $reds ]] || fail "red suites:$reds"
echo "== ok"
