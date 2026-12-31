#!/usr/bin/env bash
# From the moment bytes of a call leave, the clock runs (tests/sendgap.sh [nofix], inside tests/pg.sh): a copy of the package in which a delay is planted between the send and the first look (450 ms in flight(), 3 s in the call that
# sends a piece of a series), as tests/cancelgap.sh plants its delay. Without an argument the copy has the client as it is: (1) tests/sendgap/main.clvr reads what the call has spent (a single statement, a series whose pieces go out
# from the calls that read, one call judged): at least 400 ms and 2,900 ms; (2) the scripted cases lateA and lateB of tests/cancel (the answer 0A000 or 26000 is in the socket when the limit of 300 ms is found over): the statement is not sent again (5 queries,
# not 6); each in both forms (the calls, and the suspended calls made by tools/twins.pl --program). With `nofix`: the same copy with the lines that start the count at the send taken out (`this.leaving(clock)`): every one of
# the checks must be red.
set -uo pipefail
export CLEVER_ENGINE=${CLEVER_ENGINE:-lean}
mode=${1:-fix}
source "$(dirname "$0")/limit.sh"
cd "$(dirname "$0")/.."
here=$PWD
if [[ -e /deps ]]; then deps=/deps; else deps=$(readlink -f ../deps); fi
D=$(mktemp -d)
trap 'rc=$?; if [[ $rc == 0 ]]; then rm -rf "$D"; else echo "   (red: the logs stay in $D)"; fi' EXIT
mkdir -p "$D/pkg"
tar -C "$here" --exclude=./out -cf - . | tar -C "$D/pkg" -xf -
ln -s "$deps" "$D/deps"
cd "$D/pkg"
bad=0
perl -e '
  $f = "src/pump.clvr"; open(F, "<", $f) or exit 1; local $/; $s = <F>; close F;
  $n = () = $s =~ /  val ok = this\.sendOut(?:Async)?\(net, clock, n\)\n/g; exit 2 unless $n == 2;
  $s =~ s/(  val ok = this\.sendOut(?:Async)?\(net, clock, n\)\n)/$1  plantSpin(clock, 450u64)\n/g;
  $s .= "\ninternal fun plantSpin(clock: &mut Clock, ms: U64) {\n  val t0 = clock.now()\n  for (k in 0u64 until 4000000000u64) { if (clock.now() - t0 >= ms * 1000000u64) { break } }\n}\n";
  open(F, ">", $f) or exit 1; print F $s; close F;
  $f = "src/series.clvr"; open(F, "<", $f) or exit 1; $s = <F>; close F;
  $n = () = $s =~ /  this\.serQueue\(net, at\)\n/g; exit 3 unless $n == 1;
  $s =~ s/(  this\.serQueue\(net, at\)\n)/$1  if (this.ser.sent > WINDOW) { plantSpin(clock, 3000u64) }\n/g;
  open(F, ">", $f) or exit 1; print F $s; close F;
' || { echo "   WRONG: sendgap: the delay could not be planted (the text of flight() or serPiece() is not what the copy expects)"; exit 1; }
if [[ $mode == nofix ]]; then
  [[ $(grep -c 'this\.leaving(clock)' src/pump.clvr src/series.clvr | awk -F: '{ s += $2 } END { print s }') -ge 6 ]] || { echo "   WRONG: sendgap: no lines of leaving() to take out"; exit 1; }
  perl -ni -e 'print unless /^\s*this\.leaving\(clock\)$/' src/pump.clvr src/series.clvr
fi
cat > clever.toml << TOML
[package]
name = "pgclient"

[deps]
pgwire = { path = "$deps/pgwire", caps = [] }
kdf = { path = "$deps/kdf", caps = [] }
sasl = { path = "$deps/sasl", caps = [] }

[[bin]]
name = "sendgap"
entry = "src/sendgap.clvr"
TOML
asyncform() { rm -f src/sendgap.clvr; perl tools/twins.pl --program "$1" "$2" src/*.clvr > /dev/null; }
# the two forms of the program that reads `spent`
cp tests/sendgap/main.clvr src/sendgap.clvr
clever build --no-lock -o "$D/out" > "$D/build.log" 2>&1 || { cat "$D/build.log"; exit 1; }
asyncform tests/sendgap/main.clvr src/sendgap.clvr
clever build --no-lock -o "$D/outa" > "$D/builda.log" 2>&1 || { cat "$D/builda.log"; exit 1; }
# the scripted cases: the program of tests/cancel, in both forms
rm -f src/sendgap.clvr
(cd tests/cancel && clever build --no-lock -o "$D/cancel" > "$D/buildc.log" 2>&1) || { cat "$D/buildc.log"; exit 1; }
mkdir -p "$D/ca"
asyncform tests/cancel/main.clvr "$D/ca/main.clvr"
sed "s#path = \"../..\"#path = \"$PWD\"#" tests/cancel/clever.toml > "$D/ca/clever.toml"
(cd "$D/ca" && clever build --no-lock -o "$D/cancela" > "$D/buildca.log" 2>&1) || { cat "$D/buildca.log"; exit 1; }
red=0
for form in sync suspended; do
  b=$D/out/sendgap; [[ $form == suspended ]] && b=$D/outa/sendgap
  tmo 120 "$b" > "$D/sendgap.$form.log" 2>&1 < /dev/null
  grep -a '^sendgap' "$D/sendgap.$form.log" | sed "s/^/   [$form] /"
  n=$(grep -ac '^sendgap .*: ok$' "$D/sendgap.$form.log")
  w=$(grep -ac '^sendgap .*: WRONG$' "$D/sendgap.$form.log")
  [[ $mode == nofix || $n == 2 ]] || { echo "   WRONG: sendgap [$form]: 2 lines of ok are due, $n came"; bad=1; }
  red=$((red + w))
done
sp=${SENDGAP_PORT:-6840}
for form in sync suspended; do
  b=$D/cancel/cancel; [[ $form == suspended ]] && b=$D/cancela/cancel
  for m in lateA lateB; do
    lg="$D/srv.$form.$m.log"
    : > "$lg"
    perl "$here/tests/cancel/srv.pl" $sp $m "$lg" > /dev/null 2>&1 < /dev/null &
    s=$!
    "$here/tests/waitport.sh" $sp "$s" || { bad=1; break 2; }
    tmo 60 "$b" script $m $sp > "$D/cancel.$form.$m.log" 2>&1 < /dev/null
    grep -a '^cancel' "$D/cancel.$form.$m.log" | sed "s/^/   [$form] /"
    "$here/tests/srvsync.sh" $sp "$lg" $s || bad=1
    kill $s 2> /dev/null
    wait $s 2> /dev/null
    q=$(grep -ac '^query ' "$lg")
    echo "   sendgap [$form] $m: the server saw $q queries"
    if [[ $mode == nofix ]]; then
      [[ $q == 5 ]] || red=$((red + 1))
    else
      [[ $q == 5 ]] || { echo "   WRONG: sendgap [$form] $m: $q queries (5 are due: the statement was sent again after its limit)"; bad=1; }
      [[ $(grep -ac "^cancel script $m: .*: ok$" "$D/cancel.$form.$m.log") == 1 ]] || { echo "   WRONG: sendgap [$form] $m: no line of ok"; bad=1; }
    fi
    sp=$((sp + 1))
  done
done
if [[ $mode == nofix ]]; then
  echo "   sendgap nofix: $red checks are red without the lines that start the count at the send (due: at least 6 of 8)"
  [[ $red -ge 6 ]] || { echo "   WRONG: sendgap nofix: the planted delay is not seen without the repair ($red red of 8)"; bad=1; }
fi
[[ $bad == 0 ]] || exit 1
exit 0
