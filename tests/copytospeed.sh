#!/usr/bin/env bash
# The speed of COPY TO against psql's \copy, and of leaving one early: tests/copytospeed.sh BINARY [ROUNDS] [ROWS], inside tests/pg.sh; the program is tests/copyspeed. The rows of copyspeed; SHAPE=wide as there.
# Every way reads the same unlogged table, the server on cores 0 and 1, the client on core 2; the order turns with each round. Wall time and the processor time of the client, of whole processes. The bytes
# are counted and compared with the file of \copy. `skip` and `stop` say themselves how long skip() and copyStop() took behind the first piece, in ms: of the table once, and three times.
set -uo pipefail
bin=$1 rounds=${2:-5} rows=${3:-1000000} shape=${SHAPE:-narrow}
if [[ $shape == wide ]]; then
  make="SELECT g::int8 AS id, 'customer ' || g % 1000 AS name, 'Rotterdam' AS city, (g % 1000 || '.' || g % 1000 % 90 + 10)::numeric AS amount, (g * 1000)::numeric AS price, g % 50 AS qty, '2000-01-01 00:00:00+00'::timestamptz + (800000000 + g) * interval '1 second' AS made, g % 2 = 0 AS active, g / 2.0::float8 AS score, repeat('abcdefghijklmnopqrst', 3) AS note"
else
  make="SELECT g::int8 AS a, g % 1000003 AS b, g / 2.0::float8 AS c, 'abcdefghijklmnopqrst'::text AS d"
fi
P=$(pgrep -o -x postgres)
[[ -n $P ]] && taskset -acp 0,1 "$P" > /dev/null 2>&1
# (the Fs of a native program opens paths below its working directory only)
D=$(mktemp -d) F=sp
trap 'rm -rf "$D"' EXIT
cd "$D" || exit 1
psq() { taskset -c 2 psql -X -q -h 127.0.0.1 -p "$PGPORT" -U postgres -d postgres "$@"; }
# (a large table is read from where the last reader stands, unless that is off: the files are compared byte for byte)
psq -c "ALTER DATABASE postgres SET synchronize_seqscans = off" -c "CREATE UNLOGGED TABLE sp AS $make FROM generate_series(0, $rows - 1) g" -c "VACUUM ANALYZE sp" -c "\\copy sp to '$F.b' (format binary)" -c "\\copy sp to '$F.t'" || exit 1
b=$(stat -c %s "$F.b") t=$(stat -c %s "$F.t")
echo "copytospeed: $shape, $rows rows, the binary file has $b bytes, the text $t; load average $(cut -d' ' -f1-3 /proc/loadavg)"
run() {
  case $1 in
    psql-binary) psq -c "\\copy sp to '$F.o' (format binary)" ;;
    psql-text) psq -c "\\copy sp to '$F.o'" ;;
    ours-binary) taskset -c 2 "$bin" to-file "$rows" "$F.o" binary ;;
    ours-text) taskset -c 2 "$bin" to-file "$rows" "$F.o" text ;;
    ours-each) taskset -c 2 "$bin" to-each "$rows" "$F.o" text ;;
    ours-lend) taskset -c 2 "$bin" to-lend "$rows" x text ;;
    ours-query) taskset -c 2 "$bin" to-query "$rows" x "$shape" ;;
    psql-idle) psq -c "SELECT 1" ;;
    ours-idle) taskset -c 2 "$bin" idle 0 ;;
    skip*) taskset -c 2 "$bin" to-skip "$rows" x "${1#skip}" ;;
    stop*) taskset -c 2 "$bin" to-stop "$rows" x "${1#stop}" ;;
  esac
}
modes=(psql-binary ours-binary psql-text ours-text ours-each ours-lend ours-query psql-idle ours-idle skip1 skip3 stop1 stop3)
n=${#modes[@]}
declare -A wall cpu said
TIMEFORMAT='%R %U %S'
for ((r = 0; r < rounds; r++)); do
  for ((k = 0; k < n; k++)); do
    m=${modes[$(((k + r) % n))]}
    rm -f "$F.o"
    v=$({ time run "$m" > "$F.said" 2> "$F.err"; } 2>&1) || { echo "WRONG: $m failed ($v) $(cat "$F.err" "$F.said")"; exit 1; }
    case $m in
      *-binary) cmp -s "$F.o" "$F.b" || { echo "WRONG: $m wrote another file: $(cmp "$F.o" "$F.$(cut -c1 <<< "${m#*-}")" 2>&1 | head -1), $(stat -c %s "$F.o") bytes"; exit 1; } ;;
      psql-text | ours-text | ours-each) cmp -s "$F.o" "$F.t" || { echo "WRONG: $m wrote another file: $(cmp "$F.o" "$F.$(cut -c1 <<< "${m#*-}")" 2>&1 | head -1), $(stat -c %s "$F.o") bytes"; exit 1; } ;;
      skip* | stop*) said[$m]+="$(cat "$F.said") " ;;
    esac
    wall[$m]+="${v%% *} "
    cpu[$m]+="$(awk '{ printf "%.3f", $2 + $3 }' <<< "$v") "
  done
done
stats() { tr ' ' '\n' | grep . | sort -g | awk '{ a[NR] = $1 } END { printf "%.3f (%.3f to %.3f)", a[int((NR + 1) / 2)], a[1], a[NR] }'; }
for m in "${modes[@]}"; do
  base=psql-text; [[ $m == *-binary ]] && base=psql-binary
  ratio=$(paste -d' ' <(tr ' ' '\n' <<< "${wall[$m]}" | grep .) <(tr ' ' '\n' <<< "${wall[$base]}" | grep .) | awk '{ printf "%.4f ", $1 / $2 }' | stats)
  printf 'copytospeed: %-12s wall %s s, client CPU %s s, wall to %s %s\n' "$m" "$(stats <<< "${wall[$m]}")" "$(stats <<< "${cpu[$m]}")" "$base" "$ratio"
done
for m in skip1 skip3 stop1 stop3; do echo "copytospeed: ${m%?}() took $(stats <<< "${said[$m]}") ms with $((t * ${m: -1} / 1000000)) MB to come"; done
echo "copytospeed: load average after: $(cut -d' ' -f1-3 /proc/loadavg)"
