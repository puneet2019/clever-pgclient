#!/usr/bin/env bash
# tests/seriessr: series against the real server, with the table and the server's own sessions
# compared: transaction() with a series open (H1, H2), rollback() in the middle, ROLLBACK and COMMIT inside a series (H3, H4), a float taken as text (H5), a
# FATAL after a COMMIT (H6), answers larger than maxMessage that the program has not read yet (M1), endResult() too early, a failure at a batch's Sync, a
# script that does not parse. tests/seriessr.sh BINARY, inside tests/pg.sh.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bin=$1
out=$(dirname "$bin")
tmo 250 "$bin" > "$out/seriessr.log" 2>&1
s=$?
echo "   seriessr: $(tail -1 "$out/seriessr.log") [exit $s]"
grep -a '^WRONG' "$out/seriessr.log" | head -8 | cut -c1-360
exit $s
