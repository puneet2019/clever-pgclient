#!/usr/bin/env bash
# tests/asyncmain.sh FROM TO: puts the test program FROM at TO. With ASYNC=1 (tests/run.sh) every waiting call of the client in it is made suspended first
# (tools/twins.pl --program), so that a suite that builds its program itself (a copy of the package, because it reads what is internal) runs the same program through the suspended calls.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
if [[ ${ASYNC:-0} == 1 ]]; then
  perl "$root/tools/twins.pl" --program "$1" "$2" "$root"/src/*.clvr > /dev/null
else
  cp "$1" "$2"
fi
