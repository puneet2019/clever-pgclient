#!/usr/bin/env bash
# The statement cache inside a series, by the messages sent (tests/seriescache): the program runs against tests/seriescache/srvc.pl, which prints every message, and each section of the
# dump (from one mark to the next) is compared with what the rules say. A wrong use of the cache shows by the answers only as more 0A000 and 26000, so the messages are the evidence.
# tests/seriescache.sh BINARY (no PostgreSQL server is used).
set -uo pipefail
source "$(dirname "$0")/limit.sh"
bad=0
gone() { "$(dirname "$0")/gone.sh" "$@" || { echo "   WRONG: a process of this suite is still there after it was stopped: $*"; bad=1; }; }
bin=$1
dir=$(dirname "$0")
out=$(dirname "$bin")
port=5860
perl "$dir/seriescache/srvc.pl" $port > "$out/seriescache.dump" 2> "$out/seriescache.err" < /dev/null &
srv=$!
"$dir/waitport.sh" $port $srv || exit 1
tmo 60 "$bin" $port > "$out/seriescache.run" 2>&1 < /dev/null
rc=$?
sleep 0.5
gone "$srv"
echo "   seriescache: $(tail -1 "$out/seriescache.run") [exit $rc], $(wc -l < "$out/seriescache.dump" | tr -d ' ') messages"
# section NAME: the dump from the mark NAME to the next mark
section() { awk -v m="Q /*mark $1*/ SELECT 0" '$0 == m { on = 1; next } /^Q \/\*mark / { on = 0 } on' "$out/seriescache.dump"; }
expect() { # NAME TEXT
  local got
  got=$(section "$1")
  if [[ $got == "$2" ]]; then echo "   seriescache $1: ok"; else echo "   WRONG: seriescache $1: the messages are not those of the rules"; echo "--- got"; echo "$got"; echo "--- want"; echo "$2"; bad=1; fi
}
[[ $rc == 0 ]] || { echo "   WRONG: the program exited $rc"; bad=1; }

expect A "B N1
D
E
S
B N2
D
E
S
B N1
D
E
S
B N1
D
E
B N2
D
E
B N1
D
E
S"
# the three statements are hits whose Bind the server refuses: nothing of the window is stopped, each is refused at its own place; the entries are forgotten (closed with the next single flight)
expect B "B N1
D (ignored)
E (ignored)
S
B N2
D (ignored)
E (ignored)
S
B N1
D (ignored)
E (ignored)
S"
# the same series again: no entry is left, so every statement is parsed (the unnamed statement) and no Bind names a statement of the server
expect B2 'P "" SELECT 11
B ""
D
E
S
P "" SELECT 12
B ""
D
E
S
P "" SELECT 11
B ""
D
E
S'
# the entries that the refusals forgot are closed with the next single flight
expect B3 'C N1
C N2
P "" SELECT 13
B ""
D
E
S
P N6 SELECT 13
B N6
D
E
S
B N6
D
E
S'
expect C 'P "" DEALLOCATE ALL
B ""
D
E
P "" SELECT 13
B ""
D
E
S'
# DISCARD ALL in a series: the statement behind it is not a hit, and the cache is empty afterwards: the next single call parses again (a first use is the unnamed statement)
expect C2 'P "" DISCARD ALL
B ""
D
E
S
P "" SELECT 13
B ""
D
E
S'
expect C3 'P "" SELECT 13
B ""
D
E
S
P N8 SELECT 13
B N8
D
E
S
P "" SELECT $1
B ""
D
E
S
P N9 SELECT $1
B N9
D
E
S
B N9
D
E
S'
# an entry whose parameter the server took as text meets a float: not a hit
expect D 'P "" SELECT $1
B ""
D
E
S'
echo "   seriescache: $([[ $bad == 0 ]] && echo '8 sections, 0 wrong' || echo 'WRONG')"
exit $bad
