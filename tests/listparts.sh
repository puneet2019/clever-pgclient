#!/usr/bin/env bash
# The inner form of a value with parts (tests/listparts/main.clvr, which reads what is internal, so it is built into a throwaway copy of the package, as tests/typesarr.sh does):
# tests/listparts.sh [BUILD OPTIONS], inside tests/pg.sh. Exits 1 on a wrong case.
set -uo pipefail
export CLEVER_ENGINE=${CLEVER_ENGINE:-lean}
cd "$(dirname "$0")/.."
source tests/limit.sh
if [[ -e /deps ]]; then deps=/deps; else deps=$(readlink -f ../deps); fi
D=$(mktemp -d)
trap 'rm -rf "$D"' EXIT
cp -r src "$D/src"
tests/asyncmain.sh tests/listparts/main.clvr "$D/src/listparts.clvr"
cat > "$D/clever.toml" << TOML
[package]
name = "pgclient"

[deps]
pgwire = { path = "$deps/pgwire", caps = [] }
sasl = { path = "$deps/sasl", caps = [] }
kdf = { path = "$deps/kdf", caps = [] }

[[bin]]
name = "listparts"
entry = "src/listparts.clvr"
TOML
(cd "$D" && clever build --no-lock "$@" -o "$D/out" > "$D/build.log" 2>&1) || { cat "$D/build.log"; exit 1; }
psql -X -q -v ON_ERROR_STOP=1 -h 127.0.0.1 -p "$PGPORT" -U postgres -c "CREATE TYPE wr AS RANGE (subtype = int2)" -c "CREATE TYPE wee AS (s int2, o oid, l oid[], r wr)" -c "CREATE TYPE inn AS (x int4, during int4range)" -c "CREATE TYPE addr AS (street text, no int4, since date, days daterange, ids int8[], spans int4range[], deep inn, price numeric(9,2), more daterange)" || exit 1
tmo 200 "$D/out/listparts" "$PGPORT"
