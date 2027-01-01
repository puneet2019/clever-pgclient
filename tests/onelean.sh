#!/usr/bin/env bash
# tools/onelean.pl with a shell script in the place of Lean: tests/onelean.sh DIR. No server, no compiler. Then the same
# cases with the tool broken in seven ways, each of which must turn its own case red.
set -uo pipefail
cd "$(dirname "$0")/.."
mkdir -p "$1"
D=$(cd "$1" && pwd)
unset CLEVER_LEAN

# the stand-in: says that it began, waits until it may end, says that it ended
stub() { # TOOLCHAIN
  mkdir -p "$1/bin" "$1/lib"
  cat > "$1/bin/lean" << 'END'
#!/bin/sh
case $1 in --version) echo "Lean (version 9.9.9, a stand-in)"; exit 0 ;; esac
for a; do printf '<%s>' "$a"; done > "$SAY/$NAME.args"
echo "said by $NAME"; echo "wrong by $NAME" >&2
echo $$ > "$SAY/$NAME.pid"; mv "$SAY/$NAME.pid" "$SAY/$NAME.began"
while [ ! -e "$SAY/$NAME.end" ]; do sleep 0.02; done
exit "${CODE:-0}"
END
  chmod +x "$1/bin/lean"
}
until_file() { local i; for ((i = 0; i < 500; i++)); do [[ -e $1 ]] && return 0; sleep 0.02; done; return 1; }

ended() { # PID..: they end within ten seconds, or are killed (one that still waits for the lock)
  local p i
  for p; do for ((i = 0; i < 500; i++)); do kill -0 "$p" 2> /dev/null || break; sleep 0.02; done; done
  { kill -9 "$@"; wait "$@"; } 2> /dev/null
}

cases() { # TOOL DIR: one line for each case that is wrong
  local tool=$1 d=$2 lean a b got st
  rm -rf "$d"
  mkdir -p "$d/say"
  export SAY="$d/say"
  stub "$d/elan home/toolchains/leanprover--lean4---v4.34.0"
  lean=$(ELAN_HOME="$d/elan home" perl "$tool" "$d/one dir" 2> "$d/setup.log")
  [[ $lean == "$d/one dir/bin/lean" && -d "$d/one dir/lib" ]] || { echo "   WRONG: setup: '$lean', $(cat "$d/setup.log")"; return; }

  # the arguments, both outputs and the exit code
  touch "$SAY/args.end"
  got=$(NAME=args CODE=37 "$lean" -o 'a b.olean' '' 'c  "d" $e' 2> "$d/err"); st=$?
  [[ $st == 37 ]] || echo "   WRONG: code: $st, not 37"
  [[ $(cat "$SAY/args.args") == '<-o><a b.olean><><c  "d" $e>' ]] || echo "   WRONG: arguments: $(cat "$SAY/args.args")"
  [[ $got == 'said by args' && $(cat "$d/err") == 'wrong by args' ]] || echo "   WRONG: output: '$got', '$(cat "$d/err")'"

  # two at once: the second does not begin while the first runs; a question for the version does not wait
  NAME=a1 "$lean" -o m > /dev/null 2>&1 & a=$!
  until_file "$SAY/a1.began" || echo "   WRONG: first: it did not begin"
  NAME=b1 "$lean" -o m > /dev/null 2>&1 & b=$!
  sleep 1
  [[ ! -e "$SAY/b1.began" ]] || echo "   WRONG: overlap: the second began while the first was running"
  timeout 5 "$lean" --version > "$d/version" 2>&1
  grep -q 'version 9.9.9' "$d/version" || echo "   WRONG: version: it waited for the lock"
  touch "$SAY/a1.end"
  until_file "$SAY/b1.began" || echo "   WRONG: next: the second did not begin when the first had ended"
  touch "$SAY/b1.end"
  ended "$a" "$b"

  # one that is killed lets the next go on
  NAME=a2 "$lean" -o m > /dev/null 2>&1 & a=$!
  until_file "$SAY/a2.began" || echo "   WRONG: first: it did not begin, second round"
  NAME=b2 "$lean" -o m > /dev/null 2>&1 & b=$!
  kill -9 "$(cat "$SAY/a2.began")"
  until_file "$SAY/b2.began" || echo "   WRONG: killed: the second still waits"
  touch "$SAY/a2.end" "$SAY/b2.end"
  ended "$a" "$b"

  # the real Lean by CLEVER_LEAN; not itself; none
  stub "$d/other"
  got=$(CLEVER_LEAN="$d/other/bin/lean" perl "$tool" "$d/two") && [[ $(readlink "$d/two/lib") == "$d/other/lib" ]] || echo "   WRONG: CLEVER_LEAN: '$got'"
  [[ $(CLEVER_LEAN=$got perl "$tool" "$d/three" 2>&1) == *"of onelean already" ]] || echo "   WRONG: itself: it does not say that CLEVER_LEAN is its own link"
  ELAN_HOME="$d/none" perl "$tool" "$d/four" > /dev/null 2>&1 && echo "   WRONG: none: it found a Lean where there is none"
  return 0
}

bad=$(cases "$PWD/tools/onelean.pl" "$D/whole")
[[ -z $bad ]] || { echo "$bad"; exit 1; }
echo "   onelean: arguments, outputs and exit code come through; two do not overlap; a killed one lets the next go on"

wrong=0
plant() { # NAME CASE CHANGE: the tool with that change must be red by a line of that case
  local t="$D/plant/$1/tools/onelean.pl" out
  mkdir -p "${t%/*}"
  cp lean-toolchain "$D/plant/$1/"
  perl -pe "$3" tools/onelean.pl > "$t"; chmod +x "$t"
  ! cmp -s "$t" tools/onelean.pl || { echo "   WRONG: onelean plant $1: nothing was changed"; wrong=1; return; }
  out=$(cases "$t" "$D/plant/$1/d")
  grep -q "^   WRONG: $2: " <<< "$out" || { echo "   WRONG: onelean plant $1: not seen, or not by '$2': $out"; wrong=1; }
}
plant nolock overlap 's/^    flock .*//'
plant closed overlap 's/^    \$\^F = 1023;/    \$^F = 2;/'
plant always version 's/if \(grep \{ .* \} \@ARGV\)/if (1)/'
plant code code 's/^    exec (.*) or quit.*/    exit(system($1) ? 1 : 0);/'
plant words arguments 's/^    exec .*/    exec "\$real \@ARGV";/; s/^  my \$real = (dirname.*);/  my \$real = $1; \$real =~ s{ }{\\\\ }g;/'
plant shared killed 's/^    open my \$lock.*/    if (-e "\$dir\/lock") { sleep 1 while -e "\$dir\/lock" } open my \$lock, ">", "\$dir\/lock" or die; if (my \$k = fork) { waitpid \$k, 0; exit(\$? >> 8) if \$? & 127; unlink "\$dir\/lock"; exit(\$? >> 8) }/'
plant itself itself 's/^\$real ne \$me or quit.*//'
[[ $wrong == 0 ]] || exit 1
rm -rf "$D"
echo "   onelean: 7 plants red"
