#!/usr/bin/env bash
# tests/samelogs.sh LOG1 LOG2: do two runs of tests/run.sh say the same? The lines of the two logs are compared after what changes from run to run is taken out: the seconds of a step "[12s]", times and sizes with a unit
# ("350 ms", "1.5 s"), loads, the names of temporary directories, process numbers, and the lines of the server's own log; the numbers of the lines whose counts depend on the moment of a kill or a cut are taken out too. What is left (the counts of cases, of wrong ones, of kept rows, every word) must be the same: a change of
# behaviour shows as a changed line. The numbers before "wrong", "HIDDEN", "lost", "false" and "needless" stay: a count of wrong cases is never taken out. A time that differs by more than a second between
# the two logs is shown (as "time") and the exit is 3. A log that is missing, shorter than 50 lines or without its closing "== ok" is an error (exit 2), and so are two logs that are both so. Prints the lines that differ (at most 40,
# SAMELOGS_LINES for more) and exits 1 when there are any (3 when only times differ by more than a second, 2 for a log that is not whole).
set -uo pipefail
for f in "$1" "$2"; do
  [[ -f $f ]] || { echo "samelogs: $f is missing"; exit 2; }
  [[ $(wc -l < "$f") -ge 50 ]] || { echo "samelogs: $f has fewer than 50 lines"; exit 2; }
  [[ $(grep -av '^rc [0-9]*$' "$f" | tail -1) == '== ok' ]] || { echo "samelogs: $f does not end in '== ok' (the last line before the exit code)"; exit 2; }
done
norm() {
  perl -ne '
    next if /^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d\.\d+ UTC \[\d+\]/;   # the server'"'"'s log
    s/\[\d+s\]//g;
    s/\b\d+(?:\.\d+)?\s?(?:ms|us|µs|ns|s|MB|MiB|KB|KiB)\b/N/g;
    s/\bms \d+/ms N/g;
    s/\bload \d+(?:\.\d+)?/load N/g;
    s/\/tmp\/tmp\.\w+/\/tmp\/T/g;
    s/\b(?:pid|process|session) \d+/$1 N/g;
    s/\b(\d+)(?=\s+(?:wrong|WRONG|HIDDEN|HIDDENRB|lost|false|needless|SILENT|RETRY|EMPTY|STUCK|UNUSABLE|MISSING|OTHER|other)\b)/join("",map{chr(97+$_)}split(\/\/,$1))."\x01"/ge;   # these counts stay, as letters, so that the next line does not blur them
    s/\b(WRONG|HIDDEN|HIDDENRB|wrong|lost|false|needless true|SILENT|RETRY|EMPTY|STUCK|UNUSABLE|MISSING|OTHER|wrong:) (\d+)\b/"$1 ".join("",map{chr(97+$_)}split(\/\/,$2))."\x01"/ge;
    s/\d+/N/g if /(?:killed|reconnects|client side cut|kill kill|txkill|serieskill (?:kill|c2s|s2c|small)|failed calls|repeats hid|took effect|mayHaveRun false \d+ times|STOPPED|SLOW|MACHINE)/;   # counts that depend on when a kill or a cut strikes
    s/([a-j]+)\x01/join("",map{ord($_)-97}split(\/\/,$1))/ge;
    print;' "$1"
}
diff <(norm "$1") <(norm "$2") > "${TMPDIR:-/tmp}/samelogs.diff.$$"
rc=$?
head -${SAMELOGS_LINES:-40} "${TMPDIR:-/tmp}/samelogs.diff.$$"
rm -f "${TMPDIR:-/tmp}/samelogs.diff.$$"
# times: the same lines of the two logs (when they are as long as each other) whose times differ by more than a second
if [[ $(wc -l < "$1") == $(wc -l < "$2") ]]; then
  perl -e '
    open(my $f, "<", $ARGV[0]); open(my $g, "<", $ARGV[1]);
    sub secs { my @r = $_[0] =~ /\b(\d+(?:\.\d+)?)\s?(ms|s)\b/g; my @o; while (@r) { my ($n, $u) = splice(@r, 0, 2); push @o, $u eq "ms" ? $n / 1000 : $n } @o }
    while (defined(my $x = <$f>) and defined(my $y = <$g>)) {
      my @p = secs($x); my @q = secs($y); next unless @p == @q;
      for my $i (0 .. $#p) { if (abs($p[$i] - $q[$i]) > 1) { chomp($x, $y); print "time: ", substr($x, 0, 100), "  <>  ", substr($y, 0, 100), "\n"; last } }
    }' "$1" "$2" | head -${SAMELOGS_LINES:-40} > "${TMPDIR:-/tmp}/samelogs.time.$$"
  cat "${TMPDIR:-/tmp}/samelogs.time.$$"
  [[ $rc != 0 || ! -s "${TMPDIR:-/tmp}/samelogs.time.$$" ]] || rc=3
  rm -f "${TMPDIR:-/tmp}/samelogs.time.$$"
fi
exit $rc
