#!/usr/bin/env bash
# The suspended twins are what tools/twins.pl derives, and the tool stops where it must: tests/twins.sh.
#   1. a copy of src/ gets its twins derived again (tools/twins.pl --write), formatted, and must equal src/ byte for byte;
#   2. controls: a changed twin, an unknown receiver, a blocking primitive in a function that has a twin, a missing hand-written twin, a twin that would reach a call that has none, a helper that waits, a wait through another name, a variable that is no Core, a waiting call in a string, an indented definition, a public call in no list, a change to an original whose twin is by hand: each is found
#      (the first is made right again by deriving, the others stop the tool with exit 2 and the right words).
# The tool and the twins need perl and the compiler (clever fmt). Prints the lines that tests/run.sh counts.
set -uo pipefail
cd "$(dirname "$0")/.."
C=tools/clever.sh
OUT=${TWINS_OUT:-out/twins}
rm -rf "$OUT"
mkdir -p "$OUT"
bad=0
fresh() { # NAME: a copy of src in $OUT/NAME/src
  rm -rf "$OUT/$1"
  mkdir -p "$OUT/$1"
  cp -r src "$OUT/$1/src"
}
# 1. derived again
fresh again
perl tools/twins.pl --write "$OUT"/again/src/*.clvr > "$OUT/again.log" 2>&1 || { cat "$OUT/again.log"; echo "   WRONG: tools/twins.pl --write"; bad=1; }
"$C" fmt "$OUT"/again/src/*.clvr > "$OUT/again.fmt.log" 2>&1 || { cat "$OUT/again.fmt.log"; echo "   WRONG: clever fmt of the derived copy"; bad=1; }
if diff -r src "$OUT/again/src" > "$OUT/again.diff"; then
  echo "   twins: $(sed 's/^twins: //' "$OUT/again.log"), derived again and formatted: src/ is the same byte for byte"
else
  head -40 "$OUT/again.diff"
  echo "   WRONG: the twins in src/ are not what tools/twins.pl derives: run tools/twins.sh"
  bad=1
fi
# the waits of the runtime are in the hand-written roots only, and every wait for a socket passes the bound of 5 ms (pollAt: the C route's runtime sleeps until it)
waits=$(grep -n 'clvWait' src/*.clvr | grep -v '^[^:]*:[0-9]*: *//' || true)
nonbound=$(grep 'clvWaitReadUntil' <<< "$waits" | grep -vc 'pollAt(' || true)
outside=$(grep -vE '^src/(pump|cancel|pool)\.clvr:' <<< "$waits" | grep -c . || true)
if [[ $nonbound == 0 && $outside == 0 ]]; then echo "   twins: $(grep -c . <<< "$waits") waits of the runtime ($(grep -c clvWaitReadUntil <<< "$waits") for a socket or a poller, each with the bound of 5 ms, the rest a timer), all in pump.clvr, cancel.clvr and pool.clvr"
else echo "   WRONG: a wait of the runtime outside pump.clvr, cancel.clvr and pool.clvr ($outside), or without pollAt ($nonbound)"; bad=1; fi
# 2. controls
# a changed twin is replaced by the derived one when the tool runs again, so that the comparison above would have found it
fresh changed
perl -0pi -e 's/(\/\/ ==== twins:.*?)this\.core\.singleAsync\(/$1this.core.singleAsyncX(/s' "$OUT/changed/src/api.clvr"
if cmp -s src/api.clvr "$OUT/changed/src/api.clvr"; then
  echo "   WRONG: twins control changed: the change could not be made"
  bad=1
else
  fresh changed2
  cp "$OUT/changed/src"/*.clvr "$OUT/changed2/src/"
  perl tools/twins.pl --write "$OUT"/changed2/src/*.clvr > /dev/null 2>&1
  "$C" fmt "$OUT"/changed2/src/*.clvr > /dev/null 2>&1
  if diff -r "$OUT/changed/src" "$OUT/changed2/src" > /dev/null; then echo "   WRONG: twins control changed: a changed twin was not found"; bad=1
  else echo "   twins control changed: a changed twin differs from what is derived"; fi
fi
control() { # NAME WORDS FILE PERL: the change PERL in FILE of a copy; the tool must stop (exit 2) with WORDS
  local name=$1 what=$2 file=$3 edit=$4
  fresh "$name"
  perl -0pi -e "$edit" "$OUT/$name/src/$file"
  if cmp -s "src/$file" "$OUT/$name/src/$file"; then echo "   WRONG: twins control $name: the change could not be made"; bad=1; return; fi
  perl tools/twins.pl --write "$OUT/$name"/src/*.clvr > "$OUT/$name.log" 2>&1
  local s=$?
  if [[ $s == 2 ]] && grep -qF -- "$what" "$OUT/$name.log"; then
    echo "   twins control $name: the tool stops: $(head -1 "$OUT/$name.log" | cut -c1-140)"
  else
    echo "   WRONG: twins control $name: exit $s, wanted 2 with '$what': $(head -2 "$OUT/$name.log")"
    bad=1
  fi
}
control receiver "does not know" api.clvr 's/this\.core\.single\(net, clock, sql, p\)/xcore.single(net, clock, sql, p)/'
control blocking "blocking primitive" pump.clvr 's/(fun Core\.fill\(&mut this, net: &mut Net, clock: &mut Clock\): Bool \{\n)/$1  var evs0: Array<U8, 16> = [0; 16]\n  net.wait(this.poll, evs0, 1u64)\n/'
control missing "is missing" cancel.clvr 's/suspend fun Core\.cancelsQuietAsync.*?\n\}\n//s'
control notwin "has no twin" pump.clvr 's/(fun Core\.fill\(&mut this, net: &mut Net, clock: &mut Clock\): Bool \{\n)/$1  var q0 = queries()\n  var db = Pg(this)\n  db.batch(net, clock, q0)\n/'
# the five ways to a wrong twin without a word that the tool used to have (a helper that waits, a wait through another name, a variable that is no Core, a waiting call in a string, an indented definition), a public call that waits and is in no list,
# and a change to an original whose twin is by hand
FILL='(fun Core\.fill\(&mut this, net: &mut Net, clock: &mut Clock\): Bool \{\n)'
control helper "is not a root" pump.clvr "s/(fun Core\\.fill\\()/fun helperWait(net: &mut Net, p: U64) {\\n  var evs0: Array<U8, 16> = [0; 16]\\n  net.wait(p, evs0, 1u64)\\n}\\n\\n\$1/; s/$FILL/\$1  helperWait(net, this.poll)\\n/"
control othername "is not a root" pump.clvr "s/$FILL/\$1  var ne = net\\n  var evs0: Array<U8, 16> = [0; 16]\\n  ne.wait(this.poll, evs0, 1u64)\\n/"
control notcore "there is no such function" pump.clvr "s/$FILL/\$1  var c = this.share()\\n  c.exec(net, clock, b\"x\", params())\\n/"
control instring "stands in the text of a string" pump.clvr "s/$FILL/\$1  val sx = \"\\\${this.pause(net, clock, 1u64)}\"\\n/"
control indented "words and tools/twins.pl found" pump.clvr "s/(fun Core\\.fill\\()/  fun helperIndented() {\\n  }\\n\\n\$1/"
control locked "names Net" pump.clvr "s/(fun Core\\.fill\\()/locked class Waits(var n: U64) {\\n  fun hold(net: \\&mut Net) {\\n    n = n + 1u64\\n  }\\n}\\n\\n\$1/"
control hidden "holds the blocking primitive .wait" pump.clvr "s/(fun Core\\.fill\\()/data Kit(val net: Net, val p: U64)\\nlocked class Waits(var n: U64) {\\n  fun hold(k: \\&mut Kit) {\\n    var evs0: Array<U8, 16> = [0; 16]\\n    k.net.wait(k.p, evs0, 50u64)\\n  }\\n}\\n\\n\$1/"
control public "neither an entry nor in NOTWIN" api.clvr "s/(fun Pg\\.one\\()/fun Pg.exists(&mut this, net: &mut Net, clock: &mut Clock, sql: &Bytes): Bool = this.exec(net, clock, sql, params())\\n\\n\$1/"
control digest "waitForAsync" pump.clvr 's/(fun Core\.waitFor\(&mut this, net: &mut Net, clock: &mut Clock, interest: U64, ns: U64\): U64 \{\n)/$1  this.ticks = this.ticks + 0u64\n/'
control capname "does not know" pump.clvr "s/$FILL/\$1  var out = this.share()\\n  out.exec(net, clock, b\"x\", params())\\n/"
control innerbrace "stands in the text of a string" pump.clvr "s/$FILL/\$1  val sx = \"\\\${if (true) { false } else { this.pause(net, clock, 1u64) }}\"\\n/"
control handcall "calls the blocking" pool.clvr 's/(suspend fun PgPool\.takeAsync\([^\n]*\n  )poolTakeAsync\(/$1poolTake(/'
control handwait "is not 0u64" pump.clvr 's/var r = net\.wait\(p, evs, 0u64\)/var r = net.wait(p, evs, 200u64)/'
[[ $bad == 0 ]] && echo "   twins: 18 controls"
exit $bad
