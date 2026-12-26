#!/usr/bin/env bash
# tests/seriesn3: single cases against the real server: statements behind a ROLLBACK in transaction() (also "ROLLBACK -- AND CHAIN"), a block that
# returns false with [INSERT, COMMIT] unread, ROLLBACK PREPARED (an effect that is kept), timeoutOnce() for a script after begin(), a refused float with 3,000 rows ahead of a batch, 60
# statements of 30 KB with answers of 900 KB, finish() after rollback() led a series out, a session killed at the Sync. tests/seriesn3.sh BINARY, inside tests/pg.sh.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bin=$1
out=$(dirname "$bin")
tmo 250 "$bin" > "$out/seriesn3.log" 2>&1 < /dev/null
s=$?
tail -1 "$out/seriesn3.log" | sed 's/^/   /'
grep -a '^WRONG\|^setup' "$out/seriesn3.log" | head -8 | cut -c1-360
echo "   seriesn3: exit $s"
exit $s
