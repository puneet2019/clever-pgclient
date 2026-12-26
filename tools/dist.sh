#!/usr/bin/env bash
# clever-pgclient has no C ABI (an I/O library has no exports), so there is
# no dist/. The file is here for the layout of the other packages; it only says so.
#   tools/dist.sh
set -euo pipefail
echo "dist: clever-pgclient exports nothing to C or Wasm; there is nothing to generate"
