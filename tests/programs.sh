#!/usr/bin/env bash
# The programs of README.md ("The programs"): each fenced block that follows a line
# `<!-- program: N -->` is extracted and built as a package of its own against this one
# (tests/programs.sh build OUTDIR), then run against the server tests/pg.sh started, with
# PGPASSWORD set to the password of the role `app`; its output must be what the ```text block
# under it says (tests/programs.sh run OUTDIR [PASSWORD]; a wrong PASSWORD is the test that the
# programs then fail). Run from the package root.
set -euo pipefail
export CLEVER_ENGINE=${CLEVER_ENGINE:-lean}
cd "$(dirname "$0")/.."
cmd=${1:?build or run}
out=${2:-out/test}/programs
if [[ $cmd == build ]]; then
  rm -rf "$out"
  mkdir -p "$out"
  awk -v D="$out" '
    /^<!-- program: [0-9]+ -->$/ { n = $3; want = "code"; next }
    want == "code" && /^```clever$/ { f = D "/p" n ".clvr"; inb = 1; next }
    inb && /^```$/ { inb = 0; want = "text"; next }
    inb { print > f; next }
    want == "text" && /^```text$/ { g = D "/p" n ".want"; intext = 1; next }
    intext && /^```$/ { intext = 0; want = ""; next }
    intext { print > g }
  ' README.md
  for f in "$out"/p*.clvr; do
    n=$(basename "$f" .clvr)
    mkdir -p "$out/$n"
    mv "$f" "$out/$n/main.clvr"
    printf '[package]\nname = "%s"\n\n[deps]\npgclient = { path = "../../../.." }\n\n[[bin]]\nname = "%s"\nentry = "main.clvr"\n' "$n" "$n" > "$out/$n/clever.toml"
    (cd "$out/$n" && clever build --no-lock -o "../bin-$n" > "../$n.build.log" 2>&1) \
      || { cat "$out/$n.build.log"; exit 1; }
  done
  [[ $(ls "$out"/p*.want | wc -l) == 22 ]] || { echo "README.md: expected twenty-two programs with their output"; exit 1; }
  exit 0
fi
export PGPASSWORD=${3:-correct horse}
bad=0
# program 18 replaces this file when the COPY is whole, and only then
echo old > visits.csv
for n in p1 p2 p3 p4 p5 p6 p7 p8 p9 p10 p11 p12 p13 p14 p15 p16 p17 p18 p19 p20 p21 p22; do
  "$out/bin-$n/$n" > "$out/$n.got" 2>&1 || true
  if diff -u "$out/$n.want" "$out/$n.got" > "$out/$n.diff"; then
    echo "program $n: its output is what the README says"
  else
    echo "program $n: DIFFERS from the README"
    cat "$out/$n.diff"
    bad=1
  fi
done
# after its output is right the file is the new one, else (a wrong password) the old one; never half a file under either name
if cmp -s "$out/p18.want" "$out/p18.got"; then due=100001; else due=1; fi
got=$(wc -l < visits.csv)
if [[ $got == "$due" && ! -e visits.part ]]; then echo "program 18: its file is right ($due lines)"; else echo "program 18: WRONG FILE: $got lines, not $due, or visits.part is left"; bad=1; fi
# a file that cannot be opened (a directory has its name): exit 1, and what was there stays
if [[ $due == 100001 ]]; then
  mkdir visits.part
  s=0; "$out/bin-p18/p18" > "$out/p18.dir" 2>&1 || s=$?
  if [[ $s == 1 && -d visits.part && $(wc -l < visits.csv) == 100001 ]]; then echo "program 18: no file, exit 1, and nothing is removed"; else echo "program 18: WRONG without a file: exit $s"; bad=1; fi
  rmdir visits.part
fi
rm -rf visits.csv visits.part
exit $bad
