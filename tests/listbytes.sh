#!/usr/bin/env bash
# Hostile values for list(), inside() and dims() (tests/listbytes/main.clvr, which reads what is internal, so it is built into a throwaway copy of the package, as tests/typesarr.sh does):
# tests/listbytes.sh [BUILD OPTIONS], inside tests/pg.sh. The server judges each value too. Exits 1 on a wrong case.
set -uo pipefail
export CLEVER_ENGINE=${CLEVER_ENGINE:-lean}
cd "$(dirname "$0")/.."
source tests/limit.sh
if [[ -e /deps ]]; then deps=/deps; else deps=$(readlink -f ../deps); fi
D=$(mktemp -d)
trap 'rm -rf "$D"' EXIT
cp -r src "$D/src"
tests/asyncmain.sh tests/listbytes/main.clvr "$D/src/listbytes.clvr"
cat > "$D/clever.toml" << TOML
[package]
name = "pgclient"

[deps]
pgwire = { path = "$deps/pgwire", caps = [] }
sasl = { path = "$deps/sasl", caps = [] }
kdf = { path = "$deps/kdf", caps = [] }

[[bin]]
name = "listbytes"
entry = "src/listbytes.clvr"
TOML
(cd "$D" && clever build --no-lock "$@" -o "$D/out" > "$D/build.log" 2>&1) || { cat "$D/build.log"; exit 1; }
psql -X -q -v ON_ERROR_STOP=1 -h 127.0.0.1 -p "$PGPORT" -U postgres -c "CREATE TYPE pt AS (a int4, t text, d date, l int4[])" || exit 1
tmo 200 "$D/out/listbytes" "$PGPORT"
