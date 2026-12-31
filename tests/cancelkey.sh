#!/usr/bin/env bash
# The program tests/cancelkey/main.clvr, which reads what is internal, against a PostgreSQL server (tests/pg.sh): it is copied into a throwaway copy of the
# package, because it calls internal functions, and that copy builds and runs it. Run from the
# package root: tests/cancelkey.sh, inside tests/pg.sh. The dependencies are in ../deps (or /deps).
set -euo pipefail
export CLEVER_ENGINE=${CLEVER_ENGINE:-lean}
cd "$(dirname "$0")/.."
if [[ -e /deps ]]; then deps=/deps; else deps=$(readlink -f ../deps); fi
D=$(mktemp -d)
cp -r src "$D/src"
tests/asyncmain.sh tests/cancelkey/main.clvr "$D/src/cancelkey.clvr"
cat > "$D/clever.toml" << TOML
[package]
name = "pgclient"

[deps]
pgwire = { path = "$deps/pgwire", caps = [] }
sasl = { path = "$deps/sasl", caps = [] }
kdf = { path = "$deps/kdf", caps = [] }

[[bin]]
name = "cancelkey"
entry = "src/cancelkey.clvr"
TOML
(cd "$D" && clever build --no-lock -o "$D/out" > "$D/build.log" 2>&1) || { cat "$D/build.log"; exit 1; }
"$D/out/cancelkey" plain
# the key itself: a scripted server (tests/notices/srv.pl) that says process 77 and key 0x89ABCDEF
sp=6174
perl tests/notices/srv.pl $sp > /dev/null 2>&1 < /dev/null &
s=$!
tests/waitport.sh $sp "$s" || exit 1
"$D/out/cancelkey" scripted $sp || { kill $s 2> /dev/null || true; exit 1; }
# the scripted server ends by itself after its one connection: kill may find it gone, and with `set -e` that must not end the script
kill $s 2> /dev/null || true
# a statement in a block that the limit strikes, the cancel connection reset: two servers, one for each case
for sp2 in 6732 6733; do
  : > "$D/cancel.srv.$sp2.log"
  perl tests/cancel/srv.pl $sp2 resetfinishT "$D/cancel.srv.$sp2.log" > "$D/perl.$sp2.err" 2>&1 < /dev/null &
  eval "s$sp2=$!"
  tests/waitport.sh $sp2 "$!" || { cat "$D/perl.$sp2.err"; exit 1; }
done
"$D/out/cancelkey" block 6732 6733 || { echo "cancelkey block: exit $?"; cat "$D"/perl.67*.err "$D"/cancel.srv.67*.log 2> /dev/null; kill $s6732 $s6733 2> /dev/null || true; exit 1; }
kill $s6732 $s6733 2> /dev/null || true
