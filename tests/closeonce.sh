#!/usr/bin/env bash
# A socket is closed once, whichever copy closes it: tests/closeonce.sh [nofix] (inside tests/pg.sh). tests/closeonce/main.clvr is built by default and with --via-c, blocking and suspended, and the server's log must have the
# end of each session once. With `nofix` the repair is taken out of a copy of the package in two halves, each through C, blocking and suspended: `settle` does not tell the copies that the socket is closed (and
# transaction() closes what it finds), and transaction() does not tell them. Then the other connections die; the script fails when they do not.
set -uo pipefail
export CLEVER_ENGINE=${CLEVER_ENGINE:-lean}
here=$(cd "$(dirname "$0")/.." && pwd)
source "$here/tests/limit.sh"
if [[ -e /deps ]]; then deps=/deps; else deps=$(readlink -f "$here/../deps"); fi
mode=${1:-}
D=$(mktemp -d)
trap 'rc=$?; if [[ $rc == 0 ]]; then rm -rf "$D"; else echo "   (red: the logs stay in $D)"; fi' EXIT
bad=0

# PKG FORM OUT [--via-c]: builds the program against the package in PKG
make() {
  local pkg=$1 form=$2 o=$3
  shift 3
  mkdir -p "$o/src"
  if [[ $form == suspended ]]; then
    perl "$here/tools/twins.pl" --program "$here/tests/closeonce/main.clvr" "$o/src/main.clvr" "$pkg"/src/*.clvr > "$o/twins.log" 2>&1 || { cat "$o/twins.log"; return 1; }
  else
    cp "$here/tests/closeonce/main.clvr" "$o/src/main.clvr"
  fi
  sed "s#path = \"../..\"#path = \"$pkg\"#" "$here/tests/closeonce/clever.toml" > "$o/src/clever.toml"
  (cd "$o/src" && clever build --no-lock "$@" -o ../bin) > "$o/build.log" 2>&1 || { cat "$o/build.log"; return 1; }
}
# how many sessions with log_disconnections have ended, and how many processes they were
ended() { grep -c 'disconnection: session time' "$PGLOG"; }

if [[ $mode == nofix ]]; then
  # ways 0, 3, 5 and 9 of the program, three rounds (9: pgWith() closes what it opened, unless the counter says that a copy has); ways 1, 2, 4, 6 and 7
  for half in settle transaction; do
    due=12
    [[ $half == transaction ]] && due=15
    mkdir -p "$D/$half"
    tar -C "$here" --exclude=./out -cf - . | (mkdir -p "$D/$half/pkg" && tar -C "$D/$half/pkg" -xf -)
    ln -s "$deps" "$D/$half/deps"
    # the text must be there, once: else this run would show nothing
    if [[ $half == settle ]]; then
      perl -0pi -e '$n = s/(    this\.h = 0u64\n    this\.cpGone\(\)\n)    this\.turns\.store\(ENDED\)\n/$1/; END { exit($n == 1 ? 0 : 1) }' "$D/$half/pkg/src/pump.clvr" || { echo "   WRONG: closeonce nofix: the text of settle() is not there"; exit 1; }
    else
      perl -0pi -e '$n = s/      this\.turns\.store\(ENDED\)\n//; END { exit($n == 1 ? 0 : 1) }' "$D/$half/pkg/src/tx.clvr" || { echo "   WRONG: closeonce nofix: the text of txFinish() is not there"; exit 1; }
    fi
    for form in blocking suspended; do
      o=$D/$half/$form
      make "$D/$half/pkg" $form "$o" --via-c || exit 1
      tmo 120 "$o/bin/closeonce" > "$o/run.log" 2>&1
      n=$(grep -c '^WRONG .*: the other connections work' "$o/run.log")
      echo "   closeonce nofix [$half, $form]: in $n of 33 cases another connection was hit"
      [[ $n == "$due" ]] || { bad=1; echo "   WRONG: closeonce nofix [$half, $form]: $due are due"; tail -5 "$o/run.log"; }
    done
  done
  exit $bad
fi
for route in default via-c; do
  for form in blocking suspended; do
    o=$D/$route/$form
    flag=()
    [[ $route == via-c ]] && flag=(--via-c)
    make "$here" $form "$o" "${flag[@]}" || exit 1
    before=$(ended)
    tmo 120 "$o/bin/closeonce" > "$o/run.log" 2>&1 || bad=1
    grep -v '^ok' "$o/run.log" | grep -v '^closeonce: .* sessions$'
    due=$(sed -n 's/^closeonce: \([0-9]*\) sessions$/\1/p' "$o/run.log")
    # the server writes the line when the process ends, a moment after the client has gone
    for _ in $(seq 200); do [[ $(($(ended) - before)) -ge ${due:-0} ]] && break; sleep 0.1; done
    seen=$(($(ended) - before))
    v=ok
    [[ -n $due && $seen == "$due" ]] || { v=WRONG; bad=1; }
    echo "   closeonce [$route, $form]: $(tail -1 "$o/run.log" | sed 's/^closeonce: //'); $due sessions were opened, the server saw $seen end: $v"
  done
done
exit $bad
