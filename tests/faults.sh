#!/usr/bin/env bash
# The client against the scripted server (tests/fake, tests/faults): tests/faults.sh FAKE FAULTS
# [MODE..] runs each mode (all of them by default) with a fake server of its own on its own port,
# prints the driver's lines, and exits 1 if a driver fails or hangs (each has
# FAULT_TIMEOUT seconds, 100). `scram` also checks that the fake saw the client-final of exactly two
# exchanges (the two that are computed), `no-plaintext` that it saw one connection (the control), not two.
#   cut             the answer cut after every byte, three ways to read it
#   drip, stall     one byte at a time; a pause after every message
#   notices, deaf   8 MiB of notices before the server reads; a server that never reads
#   silent-connect, silent-login, silent-result   silence at the connection, in the login, in a result
#   fatal-idle, unasked   a FATAL while idle; a reply nobody asked for
#   scram           hostile and fair iteration counts
#   no-plaintext    options without plaintext() or a way to log in
#   scram-badsig, scram-nosig, scram-dup, no-scram, no-encoding   a login that must be refused: a wrong or no server
#                   signature, two iteration counts, no plain SCRAM-SHA-256, no client_encoding
#   flood-deaf (notices without end to a client that is sending and not read), suspended, wide-row (a row of another width), two-errors, endless-notices, early-rows, notices-row   a PortalSuspended; two errors; notices without
#                   end; rows before the flight has left (CPU measured); 64 KiB of notices before one() 's row
set -uo pipefail
fake=$1 faults=$2
shift 2
modes=("$@")
[[ ${#modes[@]} -gt 0 ]] || modes=(cut drip stall notices deaf silent-connect silent-login silent-result
  fatal-idle unasked scram no-plaintext scram-badsig scram-nosig scram-dup no-scram no-encoding suspended wide-row
  flood-deaf two-errors endless-notices early-rows notices-row)
read -r len login < <("$fake" 0 length)
bad=0
i=0
for mode in "${modes[@]}"; do
  port=$((5640 + i)); i=$((i + 1))
  case $mode in
    cut) fa="cut 0"; da="$len $login" ;;
    drip) fa="drip 1"; da= ;;
    stall) fa="stall 15"; da= ;;
    notices) fa="notices 8192"; da= ;;
    deaf) fa="deaf 0"; da= ;;
    silent-connect | silent-login | silent-result) fa="$mode 0"; da= ;;
    fatal-idle) fa="fatal-idle 100"; da= ;;
    unasked) fa="unasked 0"; da= ;;
    scram) fa="scram 1,4095,1000001,1000000,1000000,4096"; da= ;;
    no-plaintext) fa="count 0"; da= ;;
    notices-row) fa="notices-row 64"; da= ;;
    scram-badsig | scram-nosig | scram-dup | no-scram | no-encoding | suspended | wide-row | flood-deaf | two-errors | endless-notices | early-rows)
      fa="$mode 0"; da= ;;
    *) echo "faults.sh: no mode $mode"; exit 2 ;;
  esac
  log=$(mktemp)
  # shellcheck disable=SC2086
  "$fake" $port $fa 100000 > "$log" 2>&1 &
  pid=$!
  "$(dirname "$0")/waitport.sh" $port $pid || { echo "== $mode: FAILED, the fake did not start"; bad=1; continue; }
  # shellcheck disable=SC2086
  tf=$(mktemp)
  ( TIMEFORMAT='%U %S'; time timeout "${FAULT_TIMEOUT:-100}" "$faults" "$mode" $port $da ) 2> "$tf"
  s=$?
  cpu=$(tail -1 "$tf" | awk '{ printf "%.2f", $1 + $2 }')
  conns=$(grep -c '^conn ' "$log" || true)
  kill "$pid" 2> /dev/null; wait "$pid" 2> /dev/null
  extra=
  # the driver of early-rows waits 1.5 s for a server that never reads; it must not spin
  if [[ $mode == early-rows ]]; then
    echo "   early-rows: CPU $cpu s in 1.5 s of waiting"
    awk -v c="$cpu" 'BEGIN { exit !(c < 0.6) }' || { s=1; extra=" (the client used $cpu s of CPU: it spins)"; }
  fi
  if [[ $mode == scram-dup && $(grep -c '^final ' "$log") != 0 ]]; then s=1; extra=" (the client computed the first of two counts)"; fi
  if [[ $mode == scram-badsig && $(grep -c '^final ' "$log") != 1 ]]; then s=1; extra=" (the client did not answer the server's first message)"; fi
  if [[ $mode == scram && $(grep -c '^final ' "$log") != 2 ]]; then s=1; extra=" (the fake should have seen the client-final of two exchanges)"; fi
  if [[ $mode == no-plaintext && $conns != 1 ]]; then s=1; extra=" (the fake saw $conns connections, not 1)"; fi
  if [[ $s == 0 ]]; then echo "== $mode: ok"; else echo "== $mode: FAILED, exit $s$extra (the log of the fake: $log)"; cat "$log"; bad=1; fi
  [[ $s == 0 ]] && rm -f "$log" "$tf"
done
exit $bad
