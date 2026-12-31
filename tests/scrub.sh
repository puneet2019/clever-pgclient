#!/usr/bin/env bash
# What a login leaves in memory (tests/scrub/main.clvr): tests/scrub.sh, inside tests/pg.sh. The program logs in with the password `correct horse` (SCRAM) and waits on its standard input before and
# after the login; tests/scrubscan.pl reads its memory through /proc/PID/mem and counts the password, its two HMAC key blocks and the four keys of the exchange (SaltedPassword, ClientKey, StoredKey,
# ServerKey, computed from the role's verifier) in the dead part of the stack and in every other writable mapping (the heap too).
#   default build and --release: no key and no password form in the dead stack, no key anywhere else, and none before the login either (the control of the scan);
#   --release --no-zeroize-secrets (the plant): the keys are found in the dead stack. If they are not, the scan sees nothing and the suite is red.
# What it cannot see: the registers, the 256 bytes at the stack pointer and the live part of the stack above it, a secret that is held in another form (an encoding, a split or transformed
# value), and the caller's own password buffer, which holds the password (so the password is not counted outside the stack). The debug build with --no-zeroize-secrets leaves nothing whole in
# these frames, which is why the plant is the release build. Linux only: where /proc cannot be read the suite is refused, not green.
set -uo pipefail
export CLEVER_ENGINE=${CLEVER_ENGINE:-lean}
cd "$(dirname "$0")/.."
bad=0
if ! [[ -r /proc/self/maps && -r /proc/self/mem && -r /proc/self/syscall ]] || ! command -v perl > /dev/null 2>&1 || ! perl -MDigest::SHA -MMIME::Base64 -e 1 > /dev/null 2>&1; then
  echo "   scrub: REFUSED: it needs /proc/PID/maps, mem and syscall (Linux) and perl with Digest::SHA and MIME::Base64; this machine has not, so nothing was checked"
  exit 1
fi
OUT=${SCRUB_OUT:-out/scrub}
mkdir -p "$OUT"
export PGPASSWORD="correct horse"
ver=$(psql -X -At -h 127.0.0.1 -p "${PGPORT:-5432}" -U postgres -c "SELECT rolpassword FROM pg_authid WHERE rolname = 'app'") || { echo "   WRONG: no verifier of the role app"; exit 1; }
for v in default release plant; do
  case $v in
    default) flags="" ;;
    release) flags="--release" ;;
    plant) flags="--release --no-zeroize-secrets" ;;
  esac
  (cd tests/scrub && clever build --no-lock $flags -o "../../$OUT/$v") > "$OUT/$v.build.log" 2>&1 || { cat "$OUT/$v.build.log"; echo "   WRONG: clever build tests/scrub $flags"; bad=1; continue; }
  D=$(mktemp -d)
  mkfifo "$D/in"
  "$OUT/$v/scrub" < "$D/in" > "$D/out" 2>&1 &
  pid=$!
  exec 3> "$D/in"
  waitfor() { for _ in $(seq 300); do grep -q "$1" "$D/out" && return 0; sleep 0.1; done; return 1; }
  if ! waitfor "READY 0"; then echo "   WRONG: scrub $v: the program did not start"; cat "$D/out"; bad=1; exec 3>&-; kill "$pid" 2> /dev/null; rm -rf "$D"; continue; fi
  before=$(perl tests/scrubscan.pl "$pid" "$PGPASSWORD" "$ver"; echo "rc $?")
  echo go >&3
  if ! waitfor "READY 1"; then echo "   WRONG: scrub $v: the login did not finish"; cat "$D/out"; bad=1; exec 3>&-; kill "$pid" 2> /dev/null; rm -rf "$D"; continue; fi
  after=$(perl tests/scrubscan.pl "$pid" "$PGPASSWORD" "$ver"; echo "rc $?")
  echo go >&3
  wait "$pid"
  exec 3>&-
  rm -rf "$D"
  # the lines: dead-stack READ plain N ipad N opad N salted N client N stored N server N / other-memory READ ...
  field() { echo "$1" | awk -v w="$2" -v k="$3" '$1 == w { for (i = 2; i < NF; i++) if ($i == k) print $(i + 1) }'; }
  read_of() { echo "$1" | awk -v w="$2" '$1 == w { print $2 }'; }
  case "$after$before" in *"rc 2"*) echo "   scrub: REFUSED: /proc cannot be read here, nothing was checked"; exit 1 ;; esac
  keys() { local s=0 k; for k in salted client stored server; do s=$((s + $(field "$1" "$2" "$k"))); done; echo $s; }
  forms() { local s=0 k; for k in plain ipad opad; do s=$((s + $(field "$1" "$2" "$k"))); done; echo $s; }
  b_all=$(( $(keys "$before" dead-stack) + $(forms "$before" dead-stack) + $(keys "$before" other-memory) ))
  a_stack_keys=$(keys "$after" dead-stack); a_stack_forms=$(forms "$after" dead-stack); a_other_keys=$(keys "$after" other-memory)
  sbytes=$(read_of "$after" dead-stack); obytes=$(read_of "$after" other-memory)
  if [[ $v == plant ]]; then
    if [[ $a_stack_keys -ge 1 && $b_all == 0 ]]; then
      echo "   scrub $v (--release --no-zeroize-secrets): $a_stack_keys of the four keys found in $sbytes bytes of dead stack, none before the login: the scan sees what is left"
    else
      echo "   WRONG: scrub $v: the keys were not found in the dead stack ($a_stack_keys; $b_all before the login): the scan sees nothing"; echo "$after"; bad=1
    fi
  else
    a_other_plain=$(field "$after" other-memory plain)
    if [[ $a_stack_keys == 0 && $a_stack_forms == 0 && $a_other_keys == 0 && $b_all == 0 && $a_other_plain -ge 1 ]]; then
      echo "   scrub $v: after the login 0 keys and 0 password forms in $sbytes bytes of dead stack, 0 keys in $obytes bytes of other writable memory (which holds the caller's password $a_other_plain times: the scan sees it); 0 of all before it"
    else
      echo "   WRONG: scrub $v: a secret is left in memory (stack keys $a_stack_keys, stack password forms $a_stack_forms, other keys $a_other_keys, before the login $b_all)"; echo "$after"; bad=1
    fi
  fi
done
[[ $bad == 0 ]] && echo "   scrub: 3 builds checked"
exit $bad
