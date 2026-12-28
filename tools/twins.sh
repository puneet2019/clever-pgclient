#!/usr/bin/env bash
# tools/twins.sh: derives the suspended twins into src/ (tools/twins.pl --write) and formats the files. Run it after a change to any function that waits.
# tests/twins.sh checks that src/ is what this gives.
set -euo pipefail
cd "$(dirname "$0")/.."
perl tools/twins.pl --write src/*.clvr
tools/clever.sh fmt src/*.clvr
