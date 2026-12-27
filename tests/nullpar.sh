#!/usr/bin/env bash
# The NULL of a parameter goes as its value goes (tests/nullpar): tests/nullpar.sh BINARY, inside tests/pg.sh. `real`: against the server, every parameter function over
# neighbouring column types and five ways of sending. `wire`: against the dumping server tests/bytes/srv9.pl, the types of the Parse of a value and of a NULL of each function
# must be the same. Exits 1 if any check fails.
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bin=$1
log=$(dirname "$bin")
bad=0
gone() { "$(dirname "$0")/gone.sh" "$@" || { echo "   WRONG: a process of this suite is still there after it was stopped: $*"; bad=1; }; }
tmo 600 "$bin" real "${PGPORT:-5432}" > "$log/nullpar.real.log" 2>&1 || bad=1
grep -v '^ok' "$log/nullpar.real.log" | head -20
echo "   $(tail -1 "$log/nullpar.real.log")"
port=${NULLPAR_PORT:-5871}
perl "$(dirname "$0")/bytes/srv9.pl" "$port" > "$log/nullpar.dump" 2> "$log/nullpar.err" < /dev/null &
srv=$!
"$(dirname "$0")/waitport.sh" "$port" $srv || exit 1
tmo 60 "$bin" wire "$port" > "$log/nullpar.wire.log" 2>&1 || bad=1
sleep 0.5
gone "$srv"
# in the dump a Parse is `P LEN \x00SQL\x00` + the number of types (2 bytes) + the types (4 bytes each), the body's bytes escaped
perl -e '
  my %t; open(F, "<", $ARGV[0]) or die; while (<F>) { next unless /^P \d+ \\x00SELECT \$1 \/\*(\w+):(value|null)\*\/\\x00(.*)$/; $t{$1}{$2} = $3 }
  my ($n, $w) = (0, 0);
  for my $k (sort keys %t) { $n++; my ($v, $nl) = ($t{$k}{value} // "-", $t{$k}{null} // "-"); if ($v eq $nl && $v ne "-") { print "ok    nullpar wire $k: the types of the Parse of a value and of a NULL are the same ($v)\n" } else { $w++; print "WRONG nullpar wire $k: value $v, NULL $nl\n" } }
  print "nullpar wire: $n functions, $w wrong\n"; exit($w || !$n ? 1 : 0)' "$log/nullpar.dump" | tee "$log/nullpar.wirecheck.log" | grep -v '^ok'
[[ ${PIPESTATUS[0]} == 0 ]] || bad=1
exit $bad
