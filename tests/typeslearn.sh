#!/usr/bin/env bash
# learnTypes (tests/typeslearn/main.clvr, which reads what is internal, so it is built into a throwaway copy of the package, as tests/typesarr.sh does): tests/typeslearn.sh, inside
# tests/pg.sh. `real` runs against the PostgreSQL 17 server (the oracle), `bad` against the scripted server tests/typesarr/srv.pl with a catalogue put in by hand. Then the static
# check that learnTypes() is never run in secret: the query of the catalogue is in one place, and nothing in src calls the function. Exits 1 if any check fails.
set -uo pipefail
export CLEVER_ENGINE=${CLEVER_ENGINE:-lean}
cd "$(dirname "$0")/.."
source tests/limit.sh
if [[ -e /deps ]]; then deps=/deps; else deps=$(readlink -f ../deps); fi
D=$(mktemp -d)
trap 'rc=$?; if [[ $rc == 0 ]]; then rm -rf "$D"; else echo "   (red: the logs stay in $D)"; fi' EXIT
cp -r src "$D/src"
tests/asyncmain.sh tests/typeslearn/main.clvr "$D/src/typeslearn.clvr"
cat > "$D/clever.toml" << TOML
[package]
name = "pgclient"

[deps]
pgwire = { path = "$deps/pgwire", caps = [] }
sasl = { path = "$deps/sasl", caps = [] }
kdf = { path = "$deps/kdf", caps = [] }

[[bin]]
name = "typeslearn"
entry = "src/typeslearn.clvr"
TOML
(cd "$D" && clever build --no-lock -o "$D/out" > "$D/build.log" 2>&1) || { cat "$D/build.log"; exit 1; }
bin=$D/out/typeslearn
bad=0
gone() { tests/gone.sh "$@" || { echo "   WRONG: a process of this suite is still there after it was stopped: $*"; bad=1; }; }
tmo 300 "$bin" real "${PGPORT:-5432}" > "$D/real.log" 2>&1 || bad=1
grep -v '^ok' "$D/real.log"
echo "   $(tail -1 "$D/real.log")"
port=${TYPESLEARN_PORT:-6494}
perl tests/typesarr/srv.pl "$port" &
srv=$!
tests/waitport.sh "$port" $srv || exit 1
tmo 200 "$bin" bad "$port" > "$D/bad.log" 2>&1 || bad=1
grep -v '^ok' "$D/bad.log"
echo "   $(tail -1 "$D/bad.log")"
gone "$srv"
# never in secret: the catalogue is read in one place, by learnTypes() and by a pool whose options say learnTypes()
n="$(for f in src/*.clvr; do sed '/^\/\/ ==== twins/,$d' "$f"; done | grep -c 'learnText()') $(grep -l 'pg_catalog.pg_type' src/*.clvr | xargs)"
u=$(for f in src/*.clvr; do sed '/^\/\/ ==== twins/,$d' "$f"; done | grep '\.learn(' | grep -v '^fun Core\.learn(' | sed 's/^ *//' | sort | tr '\n' '|')
if [[ $n == "2 src/typecheck.clvr" && $u == 'fun Pg.learnTypes(&mut this, net: &mut Net, clock: &mut Clock): Bool = this.core.learn(net, clock)|if (!c.learn(net, clock)) {|' ]]; then echo "   learnTypes: the query of the catalogue is in one place, called by the function and by a pool that is told to"; else echo "   WRONG: learnTypes is run from the library or the catalogue is read in $n places (calls: $u)"; bad=1; fi
exit $bad
