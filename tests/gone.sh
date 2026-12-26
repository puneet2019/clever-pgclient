#!/usr/bin/env bash
# tests/gone.sh PID..: stops each process (TERM, then KILL after two seconds), waits for it, and exits 1 if any is still there (or had to be killed hard, which is
# said): a server, proxy or pooler of one suite must be gone, proven, before the next one starts: a port or a session left over can make a test pass or fail
# for the wrong reason.
bad=0
for p in "$@"; do
  [[ -n $p ]] || continue
  kill "$p" 2> /dev/null
  for _ in $(seq 20); do kill -0 "$p" 2> /dev/null || break; sleep 0.1; done
  if kill -0 "$p" 2> /dev/null; then
    echo "gone.sh: process $p did not stop on TERM; killed" >&2
    kill -9 "$p" 2> /dev/null
    sleep 0.2
    kill -0 "$p" 2> /dev/null && { echo "gone.sh: process $p is still there" >&2; bad=1; }
  fi
  wait "$p" 2> /dev/null
done
exit $bad
