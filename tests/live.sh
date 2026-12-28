#!/usr/bin/env bash
# Everything that needs a PostgreSQL server of the suite `live`, one after the other against the
# server tests/pg.sh started: tests/live.sh OUTDIR runs the README programs, the logins, the
# encodings and values, the wrong programs and the state table, each from a binary built before
# (tests/run.sh). Prints the failing lines of each and exits 1 if any binary does.
set -uo pipefail
out=$1
bad=0
one() { # NAME COMMAND..: runs it, keeps its output, prints its last line and the lines that are not ok
  local name=$1
  shift
  if "$@" > "$out/$name.log" 2>&1; then echo "   $name: $(tail -1 "$out/$name.log")"
  else echo "   $name: FAILED"; grep -v '^ok ' "$out/$name.log"; bad=1; fi
}
one programs tests/programs.sh run "$out"
# Program 2 of the README reports a failure, with exit 1, whether the table is gone or a column has
# another type (it used to end in silence and exit 0)
p2() { # NAME SQL WORD
  psql -X -q -h 127.0.0.1 -p "$PGPORT" -U postgres -d shop -c "$2" > /dev/null || return 9
  PGPASSWORD="correct horse" "$out/programs/bin-p2/p2" > "$out/p2.$1.out" 2>&1
  local s=$?
  cat "$out/p2.$1.out"
  [[ $s == 1 ]] && grep -q "$3" "$out/p2.$1.out"
}
one program-2-numeric p2 numeric "ALTER TABLE accounts ALTER balance TYPE numeric" "decode"
one program-2-no-table p2 no-table "DROP TABLE accounts" "42P01"
one login "$out/live/live" login
one latin "$out/live/live" latin
one values "$out/live/live" values
one wrong "$out/wrong/wrong"
one table "$out/table/table"
one fixes "$out/fixes/fixes" all
one second "$out/second/second"
# 300 rounds of pgWith, close() and a refused login with 40 open files at most; and no session of them
# ended without Terminate (the server, at debug1, logs `unexpected EOF on client connection` for that)
# the sessions of the programs before (a client that was cut or cancelled leaves its server process a moment) are gone: waited for as an event, up to 20 s, not guessed
for _ in $(seq 400); do
  [[ $(psql -X -q -t -A -h 127.0.0.1 -p "$PGPORT" -U postgres -d postgres -c "SELECT count(*) FROM pg_stat_activity WHERE backend_type = 'client backend' AND pid <> pg_backend_pid()") == 0 ]] && break
  sleep 0.05
done
before=$(grep -c "unexpected EOF on client connection" "$PGLOG" || true)
leak() { ( ulimit -n 40; "$out/fixes/fixes" leak ); }
one leak leak
after=$(grep -c "unexpected EOF on client connection" "$PGLOG" || true)
if [[ $before != $after ]]; then echo "   leak: $((after - before)) sessions ended without Terminate"; bad=1; fi
exit $bad
