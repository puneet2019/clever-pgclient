#!/usr/bin/env bash
# tests/speed: batch and pipeline at depths 1, 16, 128 and 1,000 against libpq in C and against pgbench: tests/speed.sh BINARY, inside tests/pg.sh.
#   Three competitors in each round, in rotating order: ours (tests/speed/main.clvr), libpq in C (tests/speed/libpq.c: PQsendQueryParams / PQsendQueryPrepared in pipeline mode,
#   binary parameters and results, every value decoded, summed and checked, the same generator and seeds, so the same keys), and pgbench (a pipeline script; text results, its
#   script interpreter in its CPU). The ratio that counts is against libpq in C; pgbench is the known yardstick and is called pgbench in every line.
#   The same table (kv: 100,000 rows, v = 3 * k), the same statement `SELECT v FROM kv WHERE k = $1`. Batch: one Sync for the depth (libpq: one PQsendPipelineSync; pgbench:
#   \startpipeline .. \endpipeline). Pipeline: a Sync for each statement (libpq: PQsendPipelineSync after each; pgbench: \syncpipeline). Protocol: our cache off is the unnamed
#   statement (libpq PQsendQueryParams; pgbench -M extended), our cache on (256 entries) is a named statement (PQsendQueryPrepared; -M prepared).
#   What differs, said once: pgbench does not decode values and has its interpreter in its CPU; both of our programs decode and sum every value. Neither libpq nor pgbench has a time
#   limit for a call, a bound on memory or mayHaveRun (see the header of libpq.c).
#   CPU: the user and system time of the client process, measured the same way for the three (bash `time` of the process); the login, the start of the program and (ours) three
#   warm-up statements are left out by subtracting the CPU of a run that does no work (0 seconds, or one transaction for pgbench), taken once for each. Server CPU is not counted.
#   Rounds: SPEED_SECS seconds each (default 2), SPEED_ROUNDS rounds (default 7), paired, the order rotating. The medians and quartiles are printed; when the quartiles of
#   statements/s or of CPU for ours or libpq in C are wider than 5% of the median, the comparison is repeated once with rounds of three times the length and says so.
#   The machine must be quiet: the load average before and after each round is printed; over 3 at the start the script stops (SPEED_ANY=1 goes on; the figures are not to be believed).
set -uo pipefail
bin=$1
dir=$(dirname "$0")
out=$(dirname "$bin")
secs0=${SPEED_SECS:-2}
rounds=${SPEED_ROUNDS:-7}
keys=100000
depths=${SPEED_DEPTHS:-"1 16 128 1000"}
la() { cut -d' ' -f1 /proc/loadavg; }
if awk -v l="$(la)" 'BEGIN { exit !(l > 3) }'; then
  echo "   speed: the load average is $(la), over 3: the machine is not quiet"
  [[ ${SPEED_ANY:-0} == 1 ]] || exit 77
fi
lib=$(ls /usr/lib/*-linux-gnu/libpq.so.5 2> /dev/null | head -1)
[[ -n $lib ]] || { echo "   WRONG: no libpq.so.5 in /usr/lib/*-linux-gnu"; exit 1; }
cc -O2 -o "$out/libpqspeed" "$dir/speed/libpq.c" "$lib" 2> "$out/libpqspeed.build.log" || { cat "$out/libpqspeed.build.log"; echo "   WRONG: libpq.c does not build"; exit 1; }
psql -X -q -v ON_ERROR_STOP=1 -h 127.0.0.1 -p "$PGPORT" -U postgres -d postgres << SQL
CREATE TABLE kv AS SELECT g::int8 AS k, 3 * g::int8 AS v FROM generate_series(1, $keys) g;
ALTER TABLE kv ADD PRIMARY KEY (k);
ANALYZE kv;
SQL
script() { # DEPTH one|each
  local d=$1 how=$2 f="$out/speed.pgb.$1.$2"
  : > "$f"
  for ((i = 1; i <= d; i++)); do echo "\\set k$i random(1, $keys)" >> "$f"; done
  echo '\startpipeline' >> "$f"
  for ((i = 1; i <= d; i++)); do
    echo "SELECT v FROM kv WHERE k = :k$i;" >> "$f"
    [[ $how == each && $i -lt $d ]] && echo '\syncpipeline' >> "$f"
  done
  echo '\endpipeline' >> "$f"
  echo "$f"
}
# timed NAME CMD..: the output goes to $out/speed.NAME.out; prints the user + system seconds of that process
timed() {
  local name=$1
  shift
  local TIMEFORMAT='%U %S'
  { time "$@" > "$out/speed.$name.out" 2>&1; } 2> "$out/speed.$name.time"
  awk '{ printf "%.4f", $1 + $2 }' "$out/speed.$name.time"
}
sorted() { sort -g; }
pick() { sort -g | awk -v w="$1" '{ a[NR] = $1 } END { i = (w == 1) ? int((NR + 3) / 4) : (w == 2) ? int((NR + 1) / 2) : int((3 * NR + 1) / 4); printf "%.3f", a[i] }'; }
bad=0
# the CPU of a run that does no work, for each: the login, the start of the program
bo=$(timed b1 "$bin" batch 1 0 0 "$keys" 1)
bl=$(timed b2 "$out/libpqspeed" batch 1 0 0 "$keys" 1)
bp=$(timed b3 pgbench -n -M extended -c 1 -j 1 -t 1 -h 127.0.0.1 -p "$PGPORT" -U postgres -f "$(script 1 one)" postgres)
echo "   speed: CPU of a run that does no work (taken off): ours $bo s, libpq in C $bl s, pgbench $bp s; load $(la)"

# compare DEPTH PROTO CACHE MODE SECS: one comparison; leaves the lines of the rounds in $out/speed.cmp.{ours,lib,pgb}
compare() {
  local d=$1 proto=$2 cache=$3 mode=$4 secs=$5 how=one f r who line n cpu t
  [[ $mode == pipeline ]] && how=each
  f=$(script "$d" "$how")
  : > "$out/speed.cmp.ours"; : > "$out/speed.cmp.lib"; : > "$out/speed.cmp.pgb"
  for ((r = 1; r <= rounds; r++)); do
    local l0
    l0=$(la)
    local order
    case $(((r - 1) % 3)) in 0) order="ours lib pgb" ;; 1) order="lib pgb ours" ;; *) order="pgb ours lib" ;; esac
    for who in $order; do
      case $who in
        ours)
          cpu=$(timed ours "$bin" "$mode" "$d" "$secs" "$cache" "$keys" "$r") || bad=1
          line=$(tail -1 "$out/speed.ours.out")
          grep -q "wrong 0" <<< "$line" || { echo "   WRONG: ours: $line"; bad=1; }
          n=$(sed -n 's/^speed [0-9]* depth [0-9]*: \([0-9]*\) statements in \([0-9]*\) ms.*/\1 \2/p' <<< "$line")
          [[ -n $n ]] || { echo "   WRONG: our program printed no result line: $line"; bad=1; n="0 1"; }
          echo "$(awk -v n="${n% *}" -v ms="${n#* }" -v c="$cpu" -v b="$bo" 'BEGIN { if (n == 0) n = 1; printf "%.1f %.3f", n / (ms / 1000), (c - b) / n * 1000000 }')" >> "$out/speed.cmp.ours" ;;
        lib)
          cpu=$(timed lib "$out/libpqspeed" "$mode" "$d" "$secs" "$cache" "$keys" "$r") || bad=1
          line=$(tail -1 "$out/speed.lib.out")
          grep -q "wrong 0" <<< "$line" || { echo "   WRONG: libpq in C: $line"; bad=1; }
          n=$(sed -n 's/^speed [0-9]* depth [0-9]*: \([0-9]*\) statements in \([0-9]*\) ms.*/\1 \2/p' <<< "$line")
          [[ -n $n ]] || { echo "   WRONG: the C program printed no result line: $line"; bad=1; n="0 1"; }
          echo "$(awk -v n="${n% *}" -v ms="${n#* }" -v c="$cpu" -v b="$bl" 'BEGIN { if (n == 0) n = 1; printf "%.1f %.3f", n / (ms / 1000), (c - b) / n * 1000000 }')" >> "$out/speed.cmp.lib" ;;
        pgb)
          cpu=$(timed pgb pgbench -n -M "$proto" -c 1 -j 1 -T "$secs" -h 127.0.0.1 -p "$PGPORT" -U postgres -f "$f" postgres) || bad=1
          t=$(sed -n 's/^number of transactions actually processed: \([0-9]*\).*/\1/p' "$out/speed.pgb.out")
          [[ -n $t ]] || { echo "   WRONG: pgbench printed no count"; bad=1; t=0; }
          echo "$(awk -v t="$t" -v d="$d" -v s="$secs" -v c="$cpu" -v b="$bp" 'BEGIN { n = t * d; if (n == 0) n = 1; printf "%.1f %.3f", n / s, (c - b) / n * 1000000 }')" >> "$out/speed.cmp.pgb" ;;
      esac
    done
    echo "   speed depth $d $proto $mode round $r: load $l0 -> $(la)"
  done
}
# wide FILE: the widest spread of the quartiles over the median, for statements/s and for CPU, in per cent
wide() {
  local s c
  s=$(awk '{ print $1 }' "$1" | pick 1); local s3; s3=$(awk '{ print $1 }' "$1" | pick 3); local sm; sm=$(awk '{ print $1 }' "$1" | pick 2)
  c=$(awk '{ print $2 }' "$1" | pick 1); local c3; c3=$(awk '{ print $2 }' "$1" | pick 3); local cm; cm=$(awk '{ print $2 }' "$1" | pick 2)
  awk -v s="$s" -v s3="$s3" -v sm="$sm" -v c="$c" -v c3="$c3" -v cm="$cm" 'BEGIN { a = (sm > 0) ? (s3 - s) / sm : 1; b = (cm > 0) ? (c3 - c) / cm : 1; if (b < 0) b = -b; printf "%.1f", 100 * (a > b ? a : b) }'
}
figures() { # FILE COL: "median (q1 to q3)"
  local m q1 q3
  m=$(awk -v c="$2" '{ print $c }' "$1" | pick 2); q1=$(awk -v c="$2" '{ print $c }' "$1" | pick 1); q3=$(awk -v c="$2" '{ print $c }' "$1" | pick 3)
  echo "$m ($q1 to $q3)"
}
for d in $depths; do
  for variant in extended:0 prepared:256; do
    proto=${variant%%:*}
    cache=${variant##*:}
    for mode in batch pipeline; do
      secs=$secs0
      compare "$d" "$proto" "$cache" "$mode" "$secs"
      note=""
      wo=$(wide "$out/speed.cmp.ours"); wl=$(wide "$out/speed.cmp.lib")
      if awk -v a="$wo" -v b="$wl" 'BEGIN { exit !(a > 5 || b > 5) }'; then
        echo "   speed depth $d $proto $mode: the quartiles are wider than 5% (ours $wo%, libpq in C $wl%): repeated with rounds of $((secs0 * 3)) s"
        compare "$d" "$proto" "$cache" "$mode" $((secs0 * 3))
        note=" [repeated with rounds of $((secs0 * 3)) s; spread ours $(wide "$out/speed.cmp.ours")%, libpq in C $(wide "$out/speed.cmp.lib")%]"
      fi
      # the paired ratios, round by round
      rl=$(paste -d' ' "$out/speed.cmp.ours" "$out/speed.cmp.lib" | awk '{ printf "%.4f\n", $1 / $3 }' | pick 2)
      rlc=$(paste -d' ' "$out/speed.cmp.ours" "$out/speed.cmp.lib" | awk '{ printf "%.4f\n", ($4 > 0) ? $2 / $4 : 0 }' | pick 2)
      rp=$(paste -d' ' "$out/speed.cmp.ours" "$out/speed.cmp.pgb" | awk '{ printf "%.4f\n", $1 / $3 }' | pick 2)
      rpc=$(paste -d' ' "$out/speed.cmp.ours" "$out/speed.cmp.pgb" | awk '{ printf "%.4f\n", ($4 > 0) ? $2 / $4 : 0 }' | pick 2)
      echo "   speed depth $d, $proto (cache $cache), $mode: statements/s: ours $(figures "$out/speed.cmp.ours" 1), libpq in C $(figures "$out/speed.cmp.lib" 1), pgbench $(figures "$out/speed.cmp.pgb" 1); CPU us a statement: ours $(figures "$out/speed.cmp.ours" 2), libpq in C $(figures "$out/speed.cmp.lib" 2), pgbench $(figures "$out/speed.cmp.pgb" 2); ours / libpq in C: statements/s $rl, CPU $rlc; ours / pgbench: statements/s $rp, CPU $rpc$note"
    done
  done
done
exit $bad
