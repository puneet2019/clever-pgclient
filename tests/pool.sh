#!/usr/bin/env bash
# The pool (tests/pool): tests/pool.sh OUTDIR CASE.. , from the package root. The programs read what is internal, so each is built in a throwaway
# copy of the package, and with ASYNC=1 the ones that wait in one line are made suspended first (tests/asyncmain.sh). Cases:
#   table  nothing of one user reaches the next: 34 things, without and with the statement cache
#   types  what the server fixed when it parsed a statement (types, settings, tables) does not reach the next user, nor a name
#   calls  one, maybe and exec on the pool: the answer outlives the connection's return, failures, the words that are refused, 1,000 calls
#   blocks use and transaction (blocking only): every way out of the block, and that nobody else's socket is closed
#   swap   a block that puts another connection in the place of its own, after a COMMIT or without one, by default and through C: what is stored is never retryable, what is lost never told as done
#   fuzz   blocks that do random things with their connection, by default and through C (tests/pool/fuzz.clvr): FUZZ="ROUNDS SEEDS" (150 2)
#   viac   calls, cases, blocks and crowd built with --via-c, where the number of a closed socket is soon another one's
#   viacage age, look, tend and once built with --via-c
#   age    how long a connection is used, another password, the figures, against the real server
#   look   the question before lending: whom the pool asks, every answer, and none, too little time for one (tests/pool/srv.pl)
#   tend   tend(), shut() from two tasks, during a login, during a look, with some who wait; a password that changes while logins are held, and setPassword() one step at a time (tests/pool/steps.txt); how long tend() keeps one; a login that has too little time left (its main is suspended by hand, both forms)
#   once   inserts through a proxy that goes silent and cuts, with ages, questions and tend(): each call is compared with the rows, nothing is there twice: ONCE="MS SEEDS" (6000 2)
#   learn  the option learnTypes(): 10 connections with and without it, a failure and the end of the time while a connection learns
#   sought a pool that learns again: a type made later, sought in vain (70 of them at once too), used before its commit, met while another connection learns; what a user learned himself; every way to meet a type; a learning that fails (both forms, its main is suspended by hand)
#   chaos  24 tasks that misbehave over 1 to 5 connections, in peace and while the server crashes: CHAOS worlds (4) each
#   bouncer the pool behind PgBouncer in transaction mode: right with the cache off, and what README says of it with the cache on; 24 tasks at once (herd.clvr), with controls that go wrong
#   cases  whose connection it is, copies, options, shut, a dead one, the random numbers, 1,000 takes with failures of ten kinds
#   reset  every answer that a server can give to the reset (tests/pool/srv.pl), and one that never comes
#   line   those who wait: a failed reset keeps the place, no handles left, the 129th blocking one, a pool without handles (its main is suspended by hand)
#   strike a cancel of the last user never reaches the statement of the next one: STRIKES rounds (800) without and with a delay in each of the two gaps
#   memory what a pool leaves in memory (tests/pool/memory.sh): blocking and suspended, default and release build, whatever ASYNC says
#   copy   COPY FROM in a pool, directly and behind PgBouncer: what a user leaves open, and 16 tasks whose every COPY is compared with the rows (tests/pool/copy.sh)
#   ratio  a suspended checkout costs at most 1.3 times a plain one (its main is suspended by hand)
#   plants one broken rule at a time (tests/pool/plants.txt): its case must turn red
# POOL_SRC: other sources than src/ (the plants)
#   crowd  48 tasks over 4 connections, blocking and suspended (its main is suspended by hand, ASYNC does nothing to it)
set -euo pipefail
export CLEVER_ENGINE=${CLEVER_ENGINE:-lean}
cd "$(dirname "$0")/.."
source tests/limit.sh
out=$1
shift
mkdir -p "$out"
if [[ -e /deps ]]; then deps=/deps; else deps=$(readlink -f ../deps); fi
D=$(mktemp -d)
trap 'rm -rf "$D"' EXIT
SRC=${POOL_SRC:-src}
export PGPORT=${PGPORT:-5533}
SRV_PORT=${SRV_PORT:-6533}

# builds tests/pool/NAME.clvr as $D/NAME/out/NAME; asis: never made suspended
build() {
  local n=$1
  mkdir -p "$D/$n"
  rm -rf "$D/$n/src" "$D/$n/out"
  cp -r "$SRC" "$D/$n/src"
  if [[ ${2:-} == asis ]]; then cp "tests/pool/$n.clvr" "$D/$n/src/zpool.clvr"; else tests/asyncmain.sh "tests/pool/$n.clvr" "$D/$n/src/zpool.clvr"; fi
  # the gaps of a cancel, 2 ms wide for the program that asks for them (tests/pool/strike.clvr)
  if [[ $n == strike ]]; then
    perl -0pi -e '$a = s{(  val r0 = pc\.running\.load\(\)\n)(  pc\.begun\.fetchAdd)}{$1  if (ms == 2001u64) { clvWaitMs(clock) }\n$2}g; $b = s{(  sentNo = r0\n)}{$1  if (ms == 2002u64) { clvWaitMs(clock) }\n}g; exit 1 if $a != 2 || $b != 2; $_ .= "\nfun clvWaitMs(clock: &mut Clock) {\n  val t = clock.now() + 2000000u64\n  for (i in 0u64 until 1000000000u64) { if (clock.now() >= t) { break } }\n}\n"' "$D/$n/src/cancel.clvr" \
      || { echo "WRONG: tests/pool strike: the delays could not be put into cancel.clvr"; return 1; }
  fi
  # setPassword() one step at a time (tests/pool/tend.clvr)
  if [[ $n == tend ]]; then cat tests/pool/steps.txt >> "$D/$n/src/pool.clvr"; fi
  cat > "$D/$n/clever.toml" << TOML
[package]
name = "pgclient"

[deps]
pgwire = { path = "$deps/pgwire", caps = [] }
sasl = { path = "$deps/sasl", caps = [] }
kdf = { path = "$deps/kdf", caps = [] }

[[bin]]
name = "$n"
entry = "src/zpool.clvr"
TOML
  (cd "$D/$n" && clever build --no-lock ${FLAGS:-} -o out > build.log 2>&1) || { cat "$D/$n/build.log"; return 1; }
}

# NAME SECONDS CMD..: runs a program beside tests/pool/srv.pl; its last line is the verdict
scripted() {
  local n=$1 sec=$2 st=0 srv
  shift 2
  perl tests/pool/srv.pl "$SRV_PORT" "$out/$n.srv.log" &
  srv=$!
  for _ in $(seq 100); do (exec 3<> "/dev/tcp/127.0.0.1/$SRV_PORT") 2> /dev/null && break; sleep 0.1; done
  tmo "$sec" "$@" > "$out/$n.log" 2>&1 || st=$?
  kill "$srv" 2> /dev/null || true
  wait "$srv" 2> /dev/null || true
  if [[ $st != 0 ]]; then cat "$out/$n.log"; echo "WRONG: tests/pool $n (status $st)"; exit 1; fi
  tail -1 "$out/$n.log"
}

# LOG PROGRAM ARGS..: a program behind tests/pool/gap.pl, which stands before a real server; ARGS follow the three ports
behind() {
  local log=$1
  shift
  tmo 300 tests/pg.sh bash -c 'g1=$1 g2=$2 prog=$3; shift 3; perl tests/pool/gap.pl "$g1" "$g2" "$PGPORT" & g=$!; trap "kill $g" EXIT
    for i in $(seq 100); do (exec 3<> "/dev/tcp/127.0.0.1/$g2") 2> /dev/null && break; sleep 0.1; done; "$prog" "$g1" "$g2" "$PGPORT" "$@"' x \
    $((SRV_PORT + 1)) $((SRV_PORT + 2)) "$@" > "$log" 2>&1
}

SETUP="CREATE SEQUENCE table_seq; CREATE FUNCTION make_temp() RETURNS int LANGUAGE plpgsql AS \$f\$ BEGIN
  CREATE TEMP TABLE accounts AS SELECT 1::int8 AS id, 997::int8 AS balance; RETURN 1; END \$f\$;"
export SETUP

for c in "$@"; do
  case $c in
    table)
      build table
      tmo 200 tests/pg.sh bash -c 'psql -X -q -h 127.0.0.1 -p "$PGPORT" -U postgres -d shop -c "$SETUP" && "$0" "$PGPORT"' "$D/table/out/table" > "$out/table.log" 2>&1 \
        || { cat "$out/table.log"; echo "WRONG: tests/pool table"; exit 1; }
      grep -v ": ok$" "$out/table.log" || true
      [[ $(grep -c "^pool table: .*: the next user: ok$" "$out/table.log") == 68 ]] && ! grep -q WRONG "$out/table.log" || { echo "WRONG: tests/pool table: 68 rows of ok are due"; exit 1; }
      echo "pool table: 68 rows ok"
      ;;
    types)
      build types
      tmo 200 tests/pg.sh bash -c 'psql -X -q -v ON_ERROR_STOP=1 -h 127.0.0.1 -p "$PGPORT" -U postgres -d shop -f tests/pool/types.sql && "$0" "$PGPORT"' "$D/types/out/types" > "$out/types.log" 2>&1 \
        || { cat "$out/types.log"; echo "WRONG: tests/pool types"; exit 1; }
      tail -1 "$out/types.log"
      ;;
    bouncer)
      build bouncer
      build herd asis
      tmo 600 tests/pg.sh bash tests/pool/bouncer.sh "$D/bouncer/out/bouncer" "$D/herd/out/herd" "${ASYNC:-0}" > "$out/bouncer.log" 2>&1 \
        || { cat "$out/bouncer.log"; echo "WRONG: tests/pool bouncer"; exit 1; }
      grep -E '^pool (bouncer: [0-9]+ right|herd )' "$out/bouncer.log"
      ;;
    calls)
      build calls
      tmo 300 tests/pg.sh "$D/calls/out/calls" "$PGPORT" > "$out/calls.log" 2>&1 || { cat "$out/calls.log"; echo "WRONG: tests/pool calls"; exit 1; }
      grep '^pool calls: [0-9]* right' "$out/calls.log"
      ;;
    blocks)
      build blocks asis
      tmo 300 tests/pg.sh "$D/blocks/out/blocks" "$PGPORT" > "$out/blocks.log" 2>&1 || { cat "$out/blocks.log"; echo "WRONG: tests/pool blocks"; exit 1; }
      grep '^pool blocks: [0-9]* right' "$out/blocks.log"
      ;;
    swap | fuzz)
      # by default and through C, where the number of a closed socket comes again at once. fuzz: FUZZ="ROUNDS SEEDS"
      read -r rounds seeds <<< "${FUZZ:-150 2}"
      for route in default c; do
        flag=$([[ $route == c ]] && echo --via-c || true)
        FLAGS=$flag build "$c" asis
        if [[ $c == swap ]]; then
          jobs=("$([[ $route == c ]] && echo 1 || echo 0)")
        else
          jobs=()
          for seed in $(seq "$seeds"); do jobs+=("$seed $rounds 0 0" "$seed $rounds 1 0" "$seed $rounds 0 1"); done
        fi
        for job in "${jobs[@]}"; do
          tmo 600 tests/pg.sh bash -c '"$0" "$PGPORT" $1' "$D/$c/out/$c" "$job" > "$out/$c.log" 2>&1 \
            || { grep -v 'LOG:' "$out/$c.log" | tail -40; echo "WRONG: tests/pool $c ($route, $job)"; exit 1; }
          grep "^pool $c: " "$out/$c.log" | sed "s/\$/ ($route, $job): ok/"
        done
      done
      ;;
    viac)
      # a pool is used blocking only, or suspended only (README): each form is a program of its own
      export FLAGS=--via-c
      for form in 0 1; do
        for k in calls cases; do
          said=$(ASYNC=$form tests/pool.sh "$out/viac$form" $k) || { echo "$said"; echo "WRONG: tests/pool viac $k"; exit 1; }
          echo "$said" | sed "s/^/via C, $([[ $form == 1 ]] && echo suspended || echo blocking): /"
        done
      done
      for k in blocks crowd; do
        said=$(tests/pool.sh "$out/viac" $k) || { echo "$said"; echo "WRONG: tests/pool viac $k"; exit 1; }
        echo "$said" | sed 's/^/via C: /'
      done
      unset FLAGS
      ;;
    viacage)
      # the programs of these cases hold one form at a time, or say themselves which one
      export FLAGS=--via-c
      for form in 0 1; do
        for k in age look; do
          said=$(ASYNC=$form tests/pool.sh "$out/viac$form" $k) || { echo "$said"; echo "WRONG: tests/pool viacage $k"; exit 1; }
          echo "$said" | sed "s/^/via C, $([[ $form == 1 ]] && echo suspended || echo blocking): /"
        done
      done
      for k in tend once; do
        said=$(ONCE="${ONCE:-6000 1}" tests/pool.sh "$out/viac" $k) || { echo "$said"; echo "WRONG: tests/pool viacage $k"; exit 1; }
        echo "$said" | sed 's/^/via C: /'
      done
      unset FLAGS
      ;;
    learn)
      build learn
      scripted learn 200 tests/pg.sh "$D/learn/out/learn" "$PGPORT" "$SRV_PORT"
      ;;
    sought)
      build sought asis
      for form in 0 1; do scripted "sought$form" 300 tests/pg.sh "$D/sought/out/sought" "$PGPORT" "$SRV_PORT" "$form"; done
      ;;
    chaos)
      build chaos asis
      tmo 900 tests/pg.sh bash tests/pool/chaos.sh "$D/chaos/out/chaos" "${CHAOS:-4}" "$out" > "$out/chaos.log" 2>&1 \
        || { cat "$out/chaos.log"; echo "WRONG: tests/pool chaos"; exit 1; }
      grep '^pool chaos' "$out/chaos.log"
      ;;
    crowd)
      build crowd asis
      tmo 40 tests/pg.sh bash -c '"$0" "$PGPORT" 0 && "$0" "$PGPORT" 1' "$D/crowd/out/crowd" > "$out/crowd.log" 2>&1 \
        || { cat "$out/crowd.log"; echo "WRONG: tests/pool crowd"; exit 1; }
      cat "$out/crowd.log"
      ;;
    strike)
      build strike asis
      tmo 400 tests/pg.sh bash -c '"$0" "$PGPORT" "$1" 0 && "$0" "$PGPORT" "$1" 1' "$D/strike/out/strike" "${STRIKES:-800}" > "$out/strike.log" 2>&1 \
        || { cat "$out/strike.log"; echo "WRONG: tests/pool strike"; exit 1; }
      cat "$out/strike.log"
      ;;
    cases)
      build cases
      tmo 300 tests/pg.sh "$D/cases/out/cases" "$PGPORT" > "$out/cases.log" 2>&1 || { cat "$out/cases.log"; echo "WRONG: tests/pool cases"; exit 1; }
      tail -1 "$out/cases.log"
      ;;
    age)
      build age
      tmo 300 tests/pg.sh "$D/age/out/age" "$PGPORT" > "$out/age.log" 2>&1 || { grep -v ': ok$' "$out/age.log"; echo "WRONG: tests/pool age"; exit 1; }
      tail -1 "$out/age.log"
      ;;
    look)
      build look
      scripted look 200 "$D/look/out/look" "$SRV_PORT"
      ;;
    tend)
      build tend asis
      for form in 0 1; do
        behind "$out/tend$form.log" "$D/tend/out/tend" $form || { grep -v ': ok$' "$out/tend$form.log"; echo "WRONG: tests/pool tend ($form)"; exit 1; }
        echo "$(grep '^pool tend: [0-9]* right' "$out/tend$form.log") ($([[ $form == 1 ]] && echo blocking || echo suspended))"
      done
      ;;
    once)
      # ONCE="MS SEEDS"; each seed with a short life and without one
      read -r ms seeds <<< "${ONCE:-6000 2}"
      build once asis
      : > "$out/once.all"
      for form in 0 1; do
        for seed in $(seq "$seeds"); do
          for life in 0 400; do
            behind "$out/once.log" "$D/once/out/once" $form "$seed" "$ms" $life || { grep -v LOG: "$out/once.log" | tail -20; echo "WRONG: tests/pool once ($form $seed $life)"; exit 1; }
            grep '^pool once: ' "$out/once.log" | sed "s/: 1\$/ ($([[ $form == 1 ]] && echo blocking || echo suspended), $seed, life $life): ok/" | tee -a "$out/once.all"
          done
        done
      done
      # runs in which nothing was silent, dead, too old or lost prove nothing
      for w in 'too old' dead silent; do grep -qE ", $w [1-9]" "$out/once.all" || { echo "WRONG: tests/pool once: nothing was $w"; exit 1; }; done
      grep -qE ' [1-9][0-9]* may have run' "$out/once.all" || { echo 'WRONG: tests/pool once: no call was lost'; exit 1; }
      ;;
    copy)
      # its main is suspended by hand; by default and through C
      : > "$out/copy.log"
      for FLAGS in "" --via-c; do
        export FLAGS
        build copy asis
        tmo 600 tests/pg.sh bash tests/pool/copy.sh "$D/copy/out/copy" "$([[ -n $FLAGS ]] && echo 'through C,' || echo 'by default,')" >> "$out/copy.log" 2>&1 \
          || { grep -v LOG: "$out/copy.log" | tail -40; echo "WRONG: tests/pool copy"; exit 1; }
      done
      unset FLAGS
      grep '^pool copy' "$out/copy.log"
      ;;
    reset)
      build reset
      scripted reset 200 "$D/reset/out/reset" "$SRV_PORT"
      ;;
    line)
      build line asis
      # 60 handles for the program: the bells of 200 waiters do not fit
      scripted line 200 bash -c 'ulimit -n 60; exec "$0" "$1"' "$D/line/out/line" "$SRV_PORT"
      ;;
    ratio)
      build ratio asis
      tmo 200 tests/pg.sh "$D/ratio/out/ratio" "$PGPORT" > "$out/ratio.log" 2>&1 || { cat "$out/ratio.log"; echo "WRONG: tests/pool ratio"; exit 1; }
      cat "$out/ratio.log"
      ;;
    memory)
      for form in 0 1; do
        for FLAGS in "" --release; do
          export FLAGS
          ASYNC=$form build memory
          w="$([[ $form == 1 ]] && echo suspended || echo blocking)${FLAGS:+, release build}"
          tmo 200 tests/pg.sh bash tests/pool/memory.sh "$D/memory/out/memory" "$w" || { echo "WRONG: tests/pool memory"; exit 1; }
        done
      done
      unset FLAGS
      ;;
    plants)
      red=0
      all=0
      while IFS='|' read -r name file kase change; do
        [[ -z $name || $name == \#* ]] && continue
        # PLANTS: only the ones whose name this pattern fits; PART="I N": the I-th of N parts
        [[ -n ${PLANTS:-} && ! $name =~ $PLANTS ]] && continue
        seen=$((${seen:-0} + 1))
        [[ -n ${PART:-} && $((seen % ${PART#* } + 1)) != "${PART% *}" ]] && continue
        if [[ $kase == bouncer && $(printf '%s\n' 1.26 "$("${PGBOUNCER:-pgbouncer}" --version | sed -n '1s/^PgBouncer //p')" | sort -V | head -1) != 1.26 ]]; then
          echo "   pool plant $name: NOT TESTED: it needs a pooler that announces what it keeps (PgBouncer 1.26)"
          continue
        fi
        # a case that is red without a plant is red with every one, and its plants show nothing: so it runs once as it is, and when it is red this is the end
        if [[ " ${based:-} " != *" $kase "* ]]; then
          based="${based:-} $kase"
          if ! STRIKES=200 tests/pool.sh "$out/base" "$kase" > "$out/base.log" 2>&1 < /dev/null; then
            echo "   WRONG: pool plants: $kase is red without a plant: $(grep -m1 'WRONG' "$out/base.log" | cut -c1-200)"
            exit 1
          fi
          echo "   pool base $kase: green without a plant"
        fi
        all=$((all + 1))
        rm -rf "$D/plant"
        cp -r src "$D/plant"
        # (two files with a blank between them: a rule that two places hold is broken in both)
        same=0
        for one in $file; do
          perl -0pi -e "$change" "$D/plant/$one"
          if cmp -s "src/$one" "$D/plant/$one"; then echo "   WRONG: pool plant $name: its text is not in $one"; same=1; fi
        done
        [[ $same == 0 ]] || continue
        # the builds of the plants have a compiler cache of their own, emptied when it is large: 1 GB (a container without a cache volume) does not hold them all
        [[ $(du -sm "$D/pc" 2> /dev/null | cut -f1) -lt 300 ]] || rm -rf "$D/pc"
        mkdir -p "$D/pc/build" "$D/pc/cleverc"
        if CLEVER_BUILD_CACHE=$D/pc/build CLEVERC_CACHE=$D/pc/cleverc POOL_SRC=$D/plant STRIKES=200 tests/pool.sh "$out/plant" "$kase" > "$out/plant.log" 2>&1 < /dev/null; then
          echo "   WRONG: pool plant $name: $kase is green"
        elif grep -qE '^clever: |^src/.*: ' "$out/plant.log" && ! grep -q '^pool ' "$out/plant.log"; then
          echo "   WRONG: pool plant $name: it does not build: $(head -1 "$out/plant.log")"
        else
          red=$((red + 1))
          echo "   pool plant $name: red ($(grep -m1 'WRONG' "$out/plant.log" | cut -c1-150))"
        fi
      done < tests/pool/plants.txt
      echo "   pool plants: $red of $all red"
      [[ $all -gt 0 && $red == "$all" ]] || exit 1
      ;;
    *) echo "unknown case $c" >&2; exit 2 ;;
  esac
done
