#!/usr/bin/env bash
# The parts without I/O (tests/parts/parts.clvr): it is copied into a throwaway copy of the
# package, because it calls internal functions, and that copy builds and runs it. Run from the
# package root: tests/parts.sh [OUTDIR]. The dependencies are in ../deps (or /deps).
set -euo pipefail
export CLEVER_ENGINE=${CLEVER_ENGINE:-lean}
cd "$(dirname "$0")/.."
if [[ -e /deps ]]; then deps=/deps; else deps=$(readlink -f ../deps); fi
D=$(mktemp -d)
cp -r src "$D/src"
cp tests/parts/parts.clvr "$D/src/parts.clvr"
cat > "$D/clever.toml" << TOML
[package]
name = "pgclient"

[deps]
pgwire = { path = "$deps/pgwire", caps = [] }
sasl = { path = "$deps/sasl", caps = [] }
kdf = { path = "$deps/kdf", caps = [] }

[[bin]]
name = "parts"
entry = "src/parts.clvr"
TOML
(cd "$D" && clever build --no-lock -o "$D/out" > "$D/build.log" 2>&1) || { cat "$D/build.log"; exit 1; }
"$D/out/parts"
