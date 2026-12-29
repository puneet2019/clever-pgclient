#!/usr/bin/env bash
# One typed row of 200 MB on a heap of 500 MiB: tests/copywide.sh BINARY, inside tests/pg.sh. Exits 1 on a wrong row, or when the heap was not enough.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
tmo 300 "$1"
