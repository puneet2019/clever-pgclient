#!/usr/bin/env bash
# After a cut message no byte may follow (tests/seriesclose). A scripted server (tests/seriesclose/srv.pl) logs the client in and reads nothing until the program has ended (the script writes a file then); the program sends a script, a batch, a pipeline (the end of its Execute and its Sync too) or a single flight of P bytes, so that the kernel takes all but the last d bytes (d = 1 to 10) and a rest waits; then it
# ends by close(), by the time limit in finish(), in rollback(), at the end of transaction(). The server writes down every byte it received. The control run is the same program with the server reading at once: the
# whole message. The bytes of each cut run must be a prefix of the control's, no longer than all but d bytes: nothing, no Terminate, may complete the cut message. P is found by a run that measures what the
# kernel takes (K) and one that measures the overhead of the message. tests/seriesclose.sh BINARY (no PostgreSQL server is used).
set -uo pipefail
bad=0
bin=$1
dir=$(dirname "$0")
out=$(dirname "$bin")
gone() { "$dir/gone.sh" "$@" || { echo "   WRONG: a process of this suite is still there after it was stopped: $*"; bad=1; }; }
P=6400
# run SLEEP KIND WAY SIZE OUTFILE: one run; the program's last line in $line
run() {
  P=$((P < 6498 ? P + 1 : 6401))   # 6401 to 6498, then from the start (each server has ended before the next one starts)
  # SLEEP 0: the server reads at once; else it reads when the program has ended (the file that is written here), not after a time
  local done="$out/seriesclose.done.$P" slp="$1"
  rm -f "$done"
  [[ $slp == 0 ]] || slp="file:$done"
  perl "$dir/seriesclose/srv.pl" $P "$5" "$slp" > /dev/null 2>&1 < /dev/null &
  local srv=$!
  "$dir/waitport.sh" $P $srv || exit 1
  line=$(timeout 60 "$bin" $P $2 $3 $4 2>&1 < /dev/null | tail -1 | cut -c1-200)
  : > "$done"
  wait $srv 2> /dev/null
  gone "$srv"
}
size() { stat -c %s "$1" 2> /dev/null || stat -f %z "$1"; }
# What the kernel takes is not a constant: on a busy machine it takes 64 KB or 128 KB more now and then. Then the message that was to be cut goes out whole, and close() rightly sends its Terminate (5 bytes) behind it: no rest
# waited and the run says nothing. Such a run is known by its bytes, the kernel is measured again and the case repeated, 8 times at most; a case that never had a rest is WRONG.
TRIES=8
# mayHaveRun in the last line of the program
ranOf() { echo "$line" | sed -n 's/.*; ran \(true\|false\);.*/\1/p'; }
closeRanOf() { echo "$line" | sed -n 's/.*; closeran \(true\|false\);.*/\1/p'; }
# whole FULL CUT: CUT is FULL, or FULL and one whole Terminate (a Terminate inside a cut message is not that: the bytes before it differ from FULL)
whole() {
  local f c
  f=$(size "$1"); c=$(size "$2")
  [[ $c -eq $f || $c -eq $((f + 5)) ]] || return 1
  head -c "$f" "$2" | cmp -s - "$1" || return 1
  [[ $c -eq $f ]] || [[ $(tail -c 5 "$2" | od -An -tx1 | tr -d ' \n') == 5800000004 ]]
}
cases=0
for kind in 3 1 2 4; do
  ways="0 1 2 3"
  [[ $kind == 4 ]] && ways="1"
  # a script or a pipeline after begin() sends its BEGIN alone first and waits for the answer (the scripted server gives none): no rest of the series can wait then
  [[ $kind == 3 || $kind == 2 ]] && ways="0 1"
  for way in $ways; do
    # the overhead of the message (the control: the server reads at once) and what the kernel takes in this way (the server sleeps, the program ends as the way says); the control of the ways 2 and 3 has begin() too
    ctl=9
    [[ $way == 2 || $way == 3 ]] && ctl=8
    P0=8000000
    run 0 $kind $ctl $P0 "$out/seriesclose.c0"
    T0=$(size "$out/seriesclose.c0")
    # what the kernel took is measured, and once more when it took the whole message (a busy machine does that now and then)
    for t in 1 2; do
      run 1.5 $kind $way $P0 "$out/seriesclose.k0"
      K=$(size "$out/seriesclose.k0")
      [[ $K -gt 100000 && $K -lt $T0 ]] && break
    done
    ov=$((T0 - P0))
    echo "   seriesclose kind $kind way $way: the message is $T0 bytes for $P0, the kernel took $K"
    [[ $K -gt 100000 && $K -lt $T0 ]] || { echo "   WRONG: seriesclose kind $kind way $way: the kernel took $K of $T0: no rest waited (VACUOUS)"; bad=1; continue; }
    for d in 1 2 10; do
      for ((try = 1; try <= TRIES; try++)); do
        pp=$((K + d - ov))
        run 0 $kind $ctl $pp "$out/seriesclose.full"
        tot=$(size "$out/seriesclose.full")
        run 1.5 $kind $way $pp "$out/seriesclose.cut"
        n=$(size "$out/seriesclose.cut")
        if whole "$out/seriesclose.full" "$out/seriesclose.cut"; then
          # the message went out whole: close() rightly sent its Terminate and the run says nothing about a cut; but what it says about mayHaveRun is judged where it is certain: after finish() (way 1) the failure of the series is
          # the program's err(), after the series was left alone for a while (way 0) it is the failure of close(); the ways 2 and 3 are inside a transaction that nobody committed, where false is right
          if [[ $way == 1 ]]; then
            [[ $(ranOf) == true ]] || { echo "   WRONG: seriesclose kind $kind way $way d $d: the message went out whole and mayHaveRun is '$(ranOf)', not true: $line"; bad=1; }
          elif [[ $way == 0 ]]; then
            [[ $(closeRanOf) == true ]] || { echo "   WRONG: seriesclose kind $kind way $way d $d: the message went out whole and mayHaveRun of close() is '$(closeRanOf)', not true: $line"; bad=1; }
          fi
          echo "   seriesclose kind $kind way $way d $d: the kernel took the whole message this time ($n bytes of $tot), try $try: measured again"
        elif [[ $((tot - n)) -gt $((d + 4096)) ]]; then
          # the cut run is short by more than d and a few KB: K was measured too large (the kernel took 64 KB less this time)
          echo "   seriesclose kind $kind way $way d $d: the cut run is short ($n bytes of $tot), try $try: measured again"
        else
          break
        fi
        run 1.5 $kind $way $P0 "$out/seriesclose.k0"
        K=$(size "$out/seriesclose.k0")
      done
      [[ $try -le $TRIES ]] || { echo "   WRONG: seriesclose kind $kind way $way d $d: no rest waited in $TRIES tries (VACUOUS)"; bad=1; }
      cases=$((cases + 1))
      ok=1
      [[ $n -lt $tot ]] || ok=0
      [[ $n -gt 0 ]] || ok=0
      head -c "$n" "$out/seriesclose.full" | cmp -s - "$out/seriesclose.cut" || ok=0
      # all but about d bytes were taken, so the cut stream is nearly the whole message: a stream a few bytes short of it at most
      [[ $((tot - n)) -le $((d + 4096)) ]] || ok=0
      if [[ $ok == 1 ]]; then :; else echo "   WRONG: seriesclose kind $kind way $way d $d: the server received $n bytes of $tot, not a prefix of the whole (or the message was completed): $line"; bad=1; fi
    done
  done
done
# A series cut inside a second piece and inside a rest says false when the statement that matters had not left. The kind 5 (a batch after begin(); a pipeline after begin() sends its BEGIN alone and waits for the answer, so no rest can wait there): [SELECT of 40 KB, INSERT,
# COMMIT padded to P bytes]: the first piece is the 40 KB statement, the second ends in the large COMMIT; the kernel takes all but the last d bytes (the Execute and the Sync are 10 and 5 of them): nothing is kept before the
# COMMIT's Execute has left, so d >= 30 says false (an exact number: 3 values of d x 2 kinds), d = 1 and 2 (the Execute whole) say true. Kind 7 (a batch outside a transaction, [SELECT of 40 KB, SELECT 1, SELECT 1 padded]):
# nothing is committed before the Sync has begun to leave: d >= 5 says false (3 values), d = 1 true or false (printed). The 40 KB statement is a piece of its own: the cut is in the second piece, in its rest.
for kind in 5 7; do
  ctl=8; cutway=6
  [[ $kind == 7 ]] && { ctl=9; cutway=1; }
  P0=8000000
  run 0 $kind $ctl $P0 "$out/seriesclose.c0"
  T0=$(size "$out/seriesclose.c0")
  run 1.5 $kind $cutway $P0 "$out/seriesclose.k0"
  K=$(size "$out/seriesclose.k0")
  ov=$((T0 - P0))
  echo "   seriesclose kind $kind: the message is $T0 bytes for $P0, the kernel took $K"
  [[ $K -gt 100000 && $K -lt $T0 ]] || { echo "   WRONG: seriesclose kind $kind: the kernel took $K of $T0: no rest waited (VACUOUS)"; bad=1; continue; }
  case $kind in 7) ds="60 20 5 1" ;; *) ds="60 40 30 2 1" ;; esac
  for d in $ds; do
    # the cut is where it has to be when the server received K bytes exactly
    for ((try = 1; try <= TRIES; try++)); do
      pp=$((K + d - ov))
      run 1.5 $kind $cutway $pp "$out/seriesclose.cut"
      n=$(size "$out/seriesclose.cut")
      [[ $n -ne $K ]] || break
      echo "   seriesclose kind $kind d $d: the kernel took $n bytes and not $K, try $try: measured again"
      run 1.5 $kind $cutway $P0 "$out/seriesclose.k0"
      K=$(size "$out/seriesclose.k0")
    done
    [[ $try -le $TRIES ]] || { echo "   WRONG: seriesclose kind $kind d $d: the cut was never at its place in $TRIES tries (VACUOUS)"; bad=1; }
    r=$(ranOf)
    cases=$((cases + 1))
    want=""
    if [[ $kind == 7 ]]; then [[ $d -ge 5 ]] && want=false; else { [[ $d -ge 30 ]] && want=false; [[ $d -le 2 ]] && want=true; }; fi
    echo "   seriesclose kind $kind d $d: mayHaveRun $r (expected ${want:-no demand})"
    if [[ -n $want && $r != $want ]]; then echo "   WRONG: seriesclose kind $kind d $d: mayHaveRun $r, expected $want: $line"; bad=1; fi
    [[ -n $r ]] || { echo "   WRONG: seriesclose kind $kind d $d: no answer: $line"; bad=1; }
  done
done
# a rest that ends in a Flush whose answers have all come (the shape of without a failure): the batch [A, SELECT 1] of kind 8, A a piece of its own (P bytes) that the kernel takes all of but its Flush (5 bytes);
# the scripted server (srvf.pl) has answered A before it reads the Flush; after 1.2 s it reads, and the series must end at once (the second piece and the Sync are built when the rest is out), not at the limit of 10 s
runf() {
  P=$((P < 6498 ? P + 1 : 6401))   # 6401 to 6498, then from the start (each server has ended before the next one starts)
  perl "$dir/seriesclose/srvf.pl" $P "$5" "$1" > /dev/null 2>&1 < /dev/null &
  local srv=$!
  "$dir/waitport.sh" $P $srv || exit 1
  line=$(timeout 60 "$bin" $P $2 $3 $4 2>&1 < /dev/null | tail -1 | cut -c1-200)
  wait $srv 2> /dev/null
  gone "$srv"
}
P0=8000000
run 0 1 9 $P0 "$out/seriesclose.c0"
ov1=$(( $(size "$out/seriesclose.c0") - P0 ))
runf 1.5 8 1 $P0 "$out/seriesclose.k0"
K=$(size "$out/seriesclose.k0")
echo "   seriesclose kind 8: the kernel took $K of the first piece"
for d in 5 1; do
  for ((try = 1; try <= TRIES; try++)); do
    pp=$((K + d - ov1))
    runf 1.2 8 7 $pp "$out/seriesclose.cut"
    ms=$(echo "$line" | sed -n 's/.*finish true ms \([0-9]*\);.*/\1/p')
    [[ -n $ms && $ms -lt 1000 ]] || break
    echo "   seriesclose kind 8 d $d: the kernel took the whole piece this time ($ms ms), try $try: measured again"
    runf 1.5 8 1 $P0 "$out/seriesclose.k0"
    K=$(size "$out/seriesclose.k0")
  done
  cases=$((cases + 1))
  echo "   seriesclose kind 8 d $d: $line"
  if [[ -n $ms && $ms -lt 1000 ]]; then echo "   WRONG: seriesclose kind 8 d $d: finished after $ms ms, before the server read: no rest waited (VACUOUS)"; bad=1; fi
  if [[ -z $ms || $ms -gt 4000 ]]; then echo "   WRONG: seriesclose kind 8 d $d: the series did not end when the server read the rest (a rest that ends in a Flush, every answer there): $line"; bad=1; fi
done
echo "   seriesclose: $cases cases, $([[ $bad == 0 ]] && echo 0 || echo some) wrong"
[[ $bad == 0 ]] || exit 1
