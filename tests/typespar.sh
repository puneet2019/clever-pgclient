#!/usr/bin/env bash
# The program tests/typespar/main.clvr (the check of the described type of a parameter that goes as text with its type open: a timestamp, a timestamptz, a
# list), inside tests/pg.sh: tests/typespar.sh [old SRCDIR]. It reads what is internal, so it is built into a throwaway copy of the package, as tests/cancelkey.sh does.
# `old SRCDIR`: the same cases on the sources in SRCDIR (a package from before the check), where the program gives its parameters as plain text, which is
# what a program could do then: the cases that must be refused are then WRONG, the table shows what was stored, and the controls are ok.
set -euo pipefail
export CLEVER_ENGINE=${CLEVER_ENGINE:-lean}
cd "$(dirname "$0")/.."
if [[ -e /deps ]]; then deps=/deps; else deps=$(readlink -f ../deps); fi
src=src
mode=new
if [[ ${1:-} == old ]]; then mode=old; src=$2; fi
D=$(mktemp -d)
trap 'rc=$?; if [[ $rc == 0 ]]; then rm -rf "$D"; else echo "   (red: the logs stay in $D)"; fi' EXIT
cp -r "$src" "$D/src"
tests/asyncmain.sh tests/typespar/main.clvr "$D/src/typespar.clvr"
if [[ $mode == old ]]; then
  perl -e 'local $/; open(F, "<", $ARGV[0]) or exit 1; $s = <F>; close F; $n = ($s =~ s/= parChecked\(params\(\), k, v\)/= params().text(v)/); exit 1 unless $n == 1; $s =~ s/builtinArray\(o\)/false/g; open(F, ">", $ARGV[0]); print F $s; close F' "$D/src/typespar.clvr" \
    || { echo "WRONG: typespar: the old form of mk could not be made"; exit 1; }
fi
cat > "$D/clever.toml" << TOML
[package]
name = "pgclient"

[deps]
pgwire = { path = "$deps/pgwire", caps = [] }
sasl = { path = "$deps/sasl", caps = [] }
kdf = { path = "$deps/kdf", caps = [] }

[[bin]]
name = "typespar"
entry = "src/typespar.clvr"
TOML
(cd "$D" && clever build --no-lock -o "$D/out" > "$D/build.log" 2>&1) || { cat "$D/build.log"; exit 1; }
"$D/out/typespar" all
