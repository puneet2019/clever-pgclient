#!/usr/bin/env bash
# The queue of notifications does not grow for good while one is always left behind (tests/notsleak/main.clvr), inside tests/pg.sh: tests/notsleak.sh. The program reads the length of the queue, which is internal, so it is
# built into a copy of the package, as tests/cancelrace.sh builds its program.
set -euo pipefail
export CLEVER_ENGINE=${CLEVER_ENGINE:-lean}
cd "$(dirname "$0")/.."
here=$PWD
if [[ -e /deps ]]; then deps=/deps; else deps=$(readlink -f ../deps); fi
D=$(mktemp -d)
trap 'rc=$?; if [[ $rc == 0 ]]; then rm -rf "$D"; else echo "   (red: the logs stay in $D)"; fi' EXIT
mkdir -p "$D/pkg"
tar -C "$here" --exclude=./out -cf - . | tar -C "$D/pkg" -xf -
ln -s "$deps" "$D/deps"
cd "$D/pkg"
tests/asyncmain.sh tests/notsleak/main.clvr src/notsleak.clvr
cat > clever.toml << TOML
[package]
name = "pgclient"

[deps]
pgwire = { path = "$deps/pgwire", caps = [] }
sasl = { path = "$deps/sasl", caps = [] }
kdf = { path = "$deps/kdf", caps = [] }

[[bin]]
name = "notsleak"
entry = "src/notsleak.clvr"
TOML
clever build --no-lock -o "$D/out" > "$D/build.log" 2>&1 || { cat "$D/build.log"; exit 1; }
bad=0
for m in len hold discard lossless; do
  timeout 250 "$D/out/notsleak" $m > "$D/run.$m.log" 2>&1 < /dev/null || bad=1
  grep -a '^notsleak' "$D/run.$m.log" | sed 's/^/   /'
  case $m in len) pat='^notsleak: .*: ok$' ;; *) pat="^notsleak $m: .*: ok\$" ;; esac
  grep -aq "$pat" "$D/run.$m.log" || { echo "   WRONG: notsleak $m: no line of ok"; bad=1; }
done
[[ $bad == 0 ]] || exit 1
