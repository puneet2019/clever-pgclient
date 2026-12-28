#!/usr/bin/env bash
# tests/pool/memory.sh PROGRAM NAME, inside tests/pg.sh: runs tests/pool/memory.clvr and reads its memory (tests/scrubscan.pl) at its four stops: before the pool, with a pool that has logged in, after setPassword() and new logins, and after shut().
# "Elsewhere" is all writable memory with the live part of the stack: a pool that a blocking main holds lies in its frame.
# Counted: the password, its two HMAC key blocks and the four keys of the SCRAM exchange. With the pool there is the vault's copy of the password and no other (the control of the scan too); nothing before, nothing after; after setPassword() one copy of the new password (a shorter one) and nothing of the old.
set -uo pipefail
prog=$1 name=$2
pw="correct horse, battery and staple"
new="short mare"
# what stays of the old one when the new one is only written over it
tail=${pw:${#new}}
admin() { psql -X -q -At -h 127.0.0.1 -p "$PGPORT" -U postgres -c "$1"; }
admin "ALTER ROLE app PASSWORD '$pw'" && admin "CREATE ROLE tail PASSWORD '$tail'" || exit 1
scrambled() { printf '%s' "$1" | perl -0777 -ne 'print join("", map { sprintf "%02x", ord($_) ^ 0x55 } split //)'; }
verifier() { admin "SELECT rolpassword FROM pg_authid WHERE rolname = '$1'"; }
vertail=$(verifier tail)
ver=$(verifier app) || { echo "WRONG: no verifier of the role app"; exit 1; }
T=$(mktemp -d)
trap 'exec 3>&-; kill "$pid" 2> /dev/null; rm -rf "$T"' EXIT
mkfifo "$T/in"
env -u PGPASSWORD "$prog" "$PGPORT" "$(scrambled "$pw")" "$(scrambled "$new")" < "$T/in" > "$T/out" 2>&1 &
pid=$!
exec 3> "$T/in"
stop() { # N PASSWORD VERIFIER: waits for the stop N and counts what there is of this password; the answer: keys and forms in the dead stack, keys elsewhere, copies of the password elsewhere
  local s=1 i
  for i in $(seq 300); do grep -q "READY $1" "$T/out" && { s=0; break; }; sleep 0.1; done
  [[ $s == 0 ]] || { echo "WRONG: pool memory $name: the program did not come to stop $1: $(tail -2 "$T/out")" >&2; return 1; }
  # it prints and then waits
  sleep 0.2
  perl tests/scrubscan.pl "$pid" "$2" "$3" live > "$T/scan" || return 1
  awk '$1 == "dead-stack" { for (i = 3; i < NF; i += 2) s += $(i + 1) } $1 == "other-memory" || $1 == "live-stack" { for (i = 3; i < NF; i += 2) { if ($i == "plain") p += $(i + 1); else if ($i !~ /pad$/) k += $(i + 1); else f += $(i + 1) } } END { print s + 0, k + 0, f + 0, p + 0 }' "$T/scan"
}
a=$(stop 0 "$pw" "$ver") || exit 1
echo go >&3
b=$(stop 1 "$pw" "$ver") || exit 1
b2=$(stop 1 "$tail" "$vertail") || exit 1
admin "ALTER ROLE app PASSWORD '$new'" || exit 1
ver2=$(verifier app)
echo go >&3
c=$(stop 2 "$pw" "$ver") || exit 1
c2=$(stop 2 "$tail" "$vertail") || exit 1
d=$(stop 2 "$new" "$ver2") || exit 1
echo go >&3
e=$(stop 3 "$pw" "$ver") || exit 1
f=$(stop 3 "$new" "$ver2") || exit 1
echo go >&3
words="(in the dead stack, keys elsewhere, key blocks elsewhere, copies of the password elsewhere)"
if [[ $a == "0 0 0 0" && $b == "0 0 0 1" && $b2 == "0 0 0 1" && $c == "0 0 0 0" && $c2 == "0 0 0 0" && $d == "0 0 0 1" && $e == "0 0 0 0" && $f == "0 0 0 0" ]]; then echo "pool memory $name: before the pool $a, with it $b, after setPassword() $c of the old one, $c2 of its end ($b2 before) and $d of the new, after shut() $e and $f $words: ok"
else echo "pool memory $name: WRONG: before the pool $a, with it $b (0 0 0 1 is due), after setPassword() $c (0 0 0 0 is due) of the old one, $c2 (0 0 0 0 is due) of its end ($b2 before, 0 0 0 1 is due) and $d (0 0 0 1 is due) of the new, after shut() $e and $f (0 0 0 0 is due) $words"; exit 1; fi
