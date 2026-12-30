#!/usr/bin/env bash
# What the casts that a refusal names do to a value (tests/castloss): tests/castloss.sh BINARY, inside tests/pg.sh. Its lines are held against tests/castloss/expected.txt, which was read line by line. Exits 1 on a
# wrong case or another table.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
dir=$(dirname "$0")
psql -X -q -v ON_ERROR_STOP=1 -h 127.0.0.1 -p "$PGPORT" -U postgres << 'S' || exit 1
DO $$
DECLARE n text;
BEGIN
  FOR n IN SELECT typname FROM pg_type
    WHERE oid IN (SELECT casttarget FROM pg_cast WHERE castcontext IN ('a', 'i') AND castsource IN ('float4'::regtype, 'float8'::regtype, 'numeric'::regtype, 'timestamp'::regtype, 'timestamptz'::regtype, 'interval'::regtype, 'date'::regtype))
       OR oid IN ('float4'::regtype, 'float8'::regtype, 'numeric'::regtype, 'timestamp'::regtype, 'timestamptz'::regtype, 'interval'::regtype, 'date'::regtype)
       OR (typcategory = 'S' AND typtype = 'b' AND oid < 16384)
  LOOP
    EXECUTE format('CREATE TABLE %I (c %I, l %I[])', 'cell_' || n, n, n);
    EXECUTE format('CREATE DOMAIN %I AS %I', 'd_' || n, n);
    EXECUTE format('CREATE TABLE %I (c %I)', 'dom_' || n, 'd_' || n);
  END LOOP;
END $$;
S
out=$(mktemp)
tmo 200 "$1" > "$out"; s=$?
lines='^(cell|place|beside a NULL float) '
grep -Ev "$lines" "$out"
if diff <(grep -E "$lines" "$out") "$dir/castloss/expected.txt" > "$out.diff"; then echo "   castloss: $(grep -cE "$lines" "$out") lines, all as expected"
else echo "WRONG the table differs from the one that was read:"; head -${CL_LINES:-20} "$out.diff"; s=1; fi
rm -f "$out" "$out.diff"
exit $s
