#!/usr/bin/perl
# srv.pl PORT OUT SLEEP: a scripted server for tests/seriesclose.sh: it logs the client in, reads nothing for SLEEP seconds (or, when SLEEP is `file:PATH`, until that file exists: the script writes it
# when the program has ended, so that no clock decides whether the program ended before the server read; 90 s at most), then reads to the end of the stream and writes every byte after the startup message to OUT
# (one connection, then it exits). It answers nothing: the program ends by its own limit or by close().
use strict; use warnings; use Socket; use Time::HiRes qw(time); $| = 1; $SIG{PIPE} = 'IGNORE';
my ($port, $out, $sleep) = @ARGV;
socket(my $L, PF_INET, SOCK_STREAM, 0) or die; setsockopt($L, SOL_SOCKET, SO_REUSEADDR, 1); bind($L, sockaddr_in($port, inet_aton('127.0.0.1'))) or die "bind $!"; listen($L, 4);
sub m1 { my ($t, $b) = @_; $t . pack('N', length($b) + 4) . $b }
my ($s, $pb);
my $tr = $ENV{SRV_TRACE}; my @t = (time);   # SRV_TRACE=file: when the server waited, accepted, read the startup message and wrote its answer (ms since it started waiting)
while (1) { accept($s, $L) or die; push @t, time; $pb = ''; last if sysread($s, $pb, 4, 0); close $s }   # a probe of waitport.sh connects and says nothing
my $b = $pb; my $l = unpack('N', $b) - 4; my $got = ''; while (length($got) < $l) { sysread($s, $got, $l - length($got), length $got) or exit }
push @t, time; syswrite($s, m1('R', pack('N', 0)) . m1('S', "client_encoding\0UTF8\0") . m1('K', pack('NN', 1, 2)) . m1('Z', 'I'));
push @t, time;
if ($tr) { open(my $tf, '>>', $tr) or die; print $tf 'accepted startup_read answered(ms from waiting): ' . join(' ', map { sprintf('%.1f', ($_ - $t[0]) * 1000) } @t[-3 .. -1]) . ' probes ' . (@t - 4), "\n"; close $tf }
if ($sleep =~ /^file:(.*)$/) { my $df = $1; for (1 .. 1800) { last if -e $df; select(undef, undef, undef, 0.05) } } else { select(undef, undef, undef, $sleep) }
open(my $f, '>', $out) or die; binmode $f; my $n = 0;
while (my $r = sysread($s, my $x, 1 << 20)) { print $f $x; $n += $r }
close $f; exit 0;
