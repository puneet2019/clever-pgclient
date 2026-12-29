#!/usr/bin/env bash
# 200 MB through a COPY on a heap of 4 MiB: tests/copymem.sh BINARY, inside tests/pg.sh. Exits 1 on a wrong count, or when the heap was not enough.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
tmo 300 "$1"
