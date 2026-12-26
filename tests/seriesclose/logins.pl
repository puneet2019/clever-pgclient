#!/usr/bin/perl
# logins.pl BINARY N PORT TRACE: N logins of tests/seriesclose (way 5) against the scripted server srv.pl, one at a time like the suite (a server per login, waitport.sh before the client). For each: the time the client
# says the login took, the time from the start of the client to its end by the wall clock of this driver, and what the server did (TRACE: accepted, startup read, answered, in ms from when it began to wait). The slowest
# ones are printed with their server line. Prints "logins: N, slowest X ms, over 400 ms: K".
use strict; use warnings; use Time::HiRes qw(time sleep);
my ($bin, $n, $port, $trace) = @ARGV; my $dir = $0; $dir =~ s{/[^/]*$}{}; unlink $trace;
my @rows;
for my $i (1 .. $n) {
  my $p = $port + ($i % 50);
  my $pid = fork; if (!$pid) { $ENV{SRV_TRACE} = $trace; open(STDOUT, '>', '/dev/null'); exec('perl', "$dir/srv.pl", $p, '/dev/null', '0') or exit 1 }
  system("$dir/../waitport.sh $p");
  my $t0 = time;
  my $o = `timeout 60 $bin $p 1 5 1000 2>&1 < /dev/null`;
  my $t1 = time;
  waitpid($pid, 0);
  my ($ms) = $o =~ /login (\d+) ms/; $ms = -1 unless defined $ms;
  open(my $f, '<', $trace); my @l = <$f>; close $f; my $sl = $l[-1] // ''; chomp $sl;
  push @rows, [$ms, ($t1 - $t0) * 1000, $sl, $o];
}
my @s = sort { $b->[0] <=> $a->[0] } @rows; my $over = grep { $_->[0] > 400 || $_->[0] < 0 } @rows;
printf("slowest %d: client login %d ms, process %.0f ms; server %s\n", $_ + 1, $s[$_][0], $s[$_][1], $s[$_][2]) for 0 .. ($#s < 7 ? $#s : 7);
printf("logins: %d, slowest %d ms, over 400 ms: %d, no answer at all: %d\n", scalar @rows, $s[0][0], $over, scalar(grep { $_->[0] < 0 } @rows));
