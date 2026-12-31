#!/usr/bin/env bash
# The lists as values (tests/typesarr/main.clvr, which reads what is internal: the number of hits of the cache, so it is built into a throwaway copy of the package, as
# tests/typespar.sh does): tests/typesarr.sh, inside tests/pg.sh. `real` runs against the PostgreSQL 17 server (the oracle both ways), `bad` against the scripted server
# tests/typesarr/srv.pl (malformed values). Exits 1 if any check fails.
set -uo pipefail
export CLEVER_ENGINE=${CLEVER_ENGINE:-lean}
cd "$(dirname "$0")/.."
source tests/limit.sh
if [[ -e /deps ]]; then deps=/deps; else deps=$(readlink -f ../deps); fi
D=$(mktemp -d)
trap 'rc=$?; if [[ $rc == 0 ]]; then rm -rf "$D"; else echo "   (red: the logs stay in $D)"; fi' EXIT
cp -r src "$D/src"
tests/asyncmain.sh tests/typesarr/main.clvr "$D/src/typesarr.clvr"
cat > "$D/clever.toml" << TOML
[package]
name = "pgclient"

[deps]
pgwire = { path = "$deps/pgwire", caps = [] }
sasl = { path = "$deps/sasl", caps = [] }
kdf = { path = "$deps/kdf", caps = [] }

[[bin]]
name = "typesarr"
entry = "src/typesarr.clvr"
TOML
(cd "$D" && clever build --no-lock -o "$D/out" > "$D/build.log" 2>&1) || { cat "$D/build.log"; exit 1; }
bin=$D/out/typesarr
bad=0
gone() { tests/gone.sh "$@" || { echo "   WRONG: a process of this suite is still there after it was stopped: $*"; bad=1; }; }
tmo 300 "$bin" real "${PGPORT:-5432}" > "$D/real.log" 2>&1 || bad=1
grep -v '^ok' "$D/real.log"
[[ $bad == 0 ]] || echo "   the last lines of the output: $(tail -3 "$D/real.log")"
echo "   $(tail -1 "$D/real.log")"
port=${TYPESARR_PORT:-6497}
perl tests/typesarr/srv.pl "$port" &
srv=$!
tests/waitport.sh "$port" $srv || exit 1
tmo 200 "$bin" bad "$port" > "$D/bad.log" 2>&1 || bad=1
grep -v '^ok' "$D/bad.log"
echo "   $(tail -1 "$D/bad.log")"
gone "$srv"
exit $bad
