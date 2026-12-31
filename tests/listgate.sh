#!/usr/bin/env bash
# Between the question for the types of a list and its statement (tests/listgate): tests/listgate.sh BINARY, inside tests/pg.sh. GATE_PORT (6150) is the port of tests/listgate/gate.pl. LISTGATE_PARTS: the parts to run.
# Exits 1 on a wrong case.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
source "$here/limit.sh"
bin=$1
D=$(mktemp -d)
export GATE=${GATE_PORT:-6150}
sql() { psql -X -q -At -v ON_ERROR_STOP=1 -h 127.0.0.1 -p "$PGPORT" -U postgres "$@"; }
sql -f "$here/listgate/tables.sql" || exit 1
perl "$here/listgate/gate.pl" "$GATE" "$PGPORT" "$D" &
gate=$!
printf %s "$bin" > "$D/bin"
trap 'kill -9 $gate 2> /dev/null; pkill -CONT -f "^$bin " 2> /dev/null; rm -rf "$D"' EXIT
"$here/waitport.sh" "$GATE" $gate || exit 1
red=0
run() { tmo 200 "$bin" "$@" || red=1; }
# another session changes the column's type: it waits for the lock that the question holds, or is done where the question has ended with its Sync
printf '%s\n' 'q() { psql -X -q -At -v ON_ERROR_STOP=1 -h 127.0.0.1 -p '"$PGPORT"' -U postgres "$@"; }' \
  'q -c "ALTER TABLE g ALTER f TYPE timestamp[] USING NULL" > /dev/null 2>&1 &' 'other=$!' \
  'for i in $(seq 1000); do kill -0 $other 2> /dev/null || exit 0' \
  '[[ $(q -c "SELECT count(*) FROM pg_locks WHERE NOT granted AND relation = '"'g'::regclass"'") -gt 0 ]] && exit 0; sleep 0.01; done; exit 1' > "$D/run1.sh"
printf '%s\n' "psql -X -q -v ON_ERROR_STOP=1 -h 127.0.0.1 -p $PGPORT -U postgres -c 'DROP FUNCTION h; CREATE FUNCTION h(timestamp[]) RETURNS text LANGUAGE sql AS \$\$ SELECT \$1::text \$\$'" > "$D/run2.sh"
printf '%s\n' "psql -X -q -v ON_ERROR_STOP=1 -h 127.0.0.1 -p $PGPORT -U postgres -c 'DROP FUNCTION h; CREATE FUNCTION h(mood2[]) RETURNS text LANGUAGE sql AS \$\$ SELECT \$1::text \$\$'" > "$D/run3.sh"
for part in ${LISTGATE_PARTS:-wire sleep stop slow server run cancel late before cut lies}; do
  case $part in
    wire)
      rm -f "$D/wire"
      run wire one
      sort -t: -k2 -n "$D/wire" > "$D/seen"
      diff "$here/listgate/wire.expect" "$D/seen" > "$D/diff" || { echo "WRONG wire: the messages (<: due, >: seen)"; cat "$D/diff"; red=1; } ;;
    sleep) for kind in one begin batch pipeline old oldlist oldbatch oldpipe; do run $part $kind; done ;;
    stop)
      for kind in one begin batch pipeline; do run stop $kind; done
      [[ -e $D/runfailed ]] && { echo "WRONG stop: the client was not stopped"; red=1; } ;;
    slow) run slow pipeline ;;
    server) for kind in one begin batch pipeline old oldlist; do run $part $kind; done ;;
    run)
      for kind in one begin batch pipeline; do
        run run $kind 1
        sql -c "ALTER TABLE g ALTER f TYPE float8[] USING NULL" || red=1
        for n in 2 3; do
          [[ $n == 3 && $kind != one && $kind != begin ]] && continue
          t=$([[ $n == 2 ]] && echo float8 || echo mood)
          sql -c "SET client_min_messages = warning; DROP FUNCTION IF EXISTS h; CREATE FUNCTION h($t[]) RETURNS text LANGUAGE sql AS \$\$ SELECT \$1::text \$\$" || red=1
          run run $kind $n
        done
      done
      [[ -e $D/runfailed ]] && { echo "WRONG run: the other session did not do its work"; red=1; } ;;
    cancel)
      for kind in one begin batch pipeline old oldlist oldbatch oldpipe; do
        rm -f "$D/held" "$D/cancelled"
        touch "$D/wait"
        run cancel $kind
        rm -f "$D/wait"
      done ;;
    late)
      for kind in one batch old oldlist oldbatch; do
        rm -f "$D/taken"
        echo 2000 > "$D/late"
        run late $kind
        rm -f "$D/late"
      done ;;
    before) for kind in one begin batch pipeline; do run before $kind; done ;;
    cut) for kind in one begin batch pipeline old oldlist oldbatch; do run cut $kind; done ;;
    lies)
      rm -f "$D/wire"
      for kind in one begin batch pipeline; do run lies $kind; done
      # nothing is bound behind an answer that lies (2, 8 and 12 in a series: see main.clvr)
      grep '^lie:' "$D/wire" | sort | uniq -c > "$D/after"
      n=$(grep -c . "$D/after")
      grep 'B' "$D/after" | grep -v ' lie:\(2\|8\|12\) P\[20,0\]DSP\[20\]BD' > "$D/bound"
      [[ $n -ge 19 && ! -s $D/bound ]] || { echo "WRONG lies: a Bind went out ($n lines)"; cat "$D/after"; red=1; } ;;
  esac
done
"$here/gone.sh" $gate 2> /dev/null
exit $red
