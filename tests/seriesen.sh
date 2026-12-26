#!/usr/bin/env bash
# a session that the server ended (FATAL, or client_encoding changed) inside a series that is led out by rollback() or by the end of
# transaction(), then what a program does next: err(), finish() twice, skip(), another series. Each combination runs in a process of its own with a limit of 3 s: a call that never returns is a failure, and the line says which sequence hung.
# tests/seriesen.sh BINARY, inside tests/pg.sh.
set -uo pipefail
bin=$1
bad=0; n=0; hung=0; walled=0
for w in 0 1; do for nx in 1 2; do for a in 0 1 2 3 4 5 6 7 8; do for y in "0 0 0 0" "1 0 0 0" "1 1 9 1"; do
  o=$(timeout 3 "$bin" $w $nx 0 $y $a 2>&1 < /dev/null); e=$?
  n=$((n + 1))
  # the wall ("internal: no progress") is never a normal way out of a call
  if echo "$o" | grep -aq "no progress"; then walled=$((walled + 1)); bad=1; [[ $walled -le 5 ]] && echo "   THE WALL ENDED A CALL: what $w next $nx many/tx/front/execs $y after $a"; fi
  if [[ $e != 0 ]]; then hung=$((hung + 1)); bad=1; [[ $hung -le 5 ]] && echo "   NEVER RETURNED (exit $e): what $w next $nx many/tx/front/execs $y after $a: $(echo "$o" | tail -2 | tr '\n' ' ' | cut -c1-200)"; fi
done; done; done; done
echo "   seriesen: $n sequences, $hung never returned, $walled ended by the wall"
[[ $bad == 0 ]] || exit 1
