#!/usr/bin/perl
# srvf.pl PORT OUT SLEEP: a scripted server for the batch [A, SELECT 1] of tests/seriesclose.sh (kind 8): it logs the client in, answers statement A at once (ParseComplete, BindComplete, RowDescription, DataRow,
# CommandComplete: all the answers of the first piece come before the Flush behind it has been read: it reads one byte of the piece first), reads nothing for SLEEP seconds, then reads to the Sync that ends the stream and answers the second statement and the
# Sync (CommandComplete, ReadyForQuery). The bytes it received go to OUT. One connection, then it exits (a probe of waitport.sh is ignored).
use strict; use warnings; use Socket; $| = 1; $SIG{PIPE} = 'IGNORE';
my ($port, $out, $sleep) = @ARGV;
socket(my $L, PF_INET, SOCK_STREAM, 0) or die; setsockopt($L, SOL_SOCKET, SO_REUSEADDR, 1); bind($L, sockaddr_in($port, inet_aton('127.0.0.1'))) or die "bind $!"; listen($L, 4);
sub m1 { my ($t, $b) = @_; $t . pack('N', length($b) + 4) . $b }
sub answer { my ($name, $params) = @_; m1('1', '') . m1('2', '') . m1('t', $params ? pack('nN', 1, 17) : pack('n', 0)) . m1('T', pack('n', 1) . "$name\0" . pack('NnNnNn', 0, 0, 23, 4, 0xFFFFFFFF, 1)) . m1('D', pack('nN', 1, 4) . pack('N', 5)) . m1('C', "SELECT 1\0") }
my ($s, $pb);
while (1) { accept($s, $L) or die; $pb = ''; last if sysread($s, $pb, 4, 0); close $s }
my $b = $pb; my $l = unpack('N', $b) - 4; my $got = ''; while (length($got) < $l) { sysread($s, $got, $l - length($got), length $got) or exit }
syswrite($s, m1('R', pack('N', 0)) . m1('S', "client_encoding\0UTF8\0") . m1('K', pack('NN', 1, 2)) . m1('Z', 'I'));
open(my $f, '>', $out) or die; binmode $f; my $tail = '';
# the client must have sent something before an answer is legal: one byte is read, then the answers go out, then nothing is read for SLEEP seconds
sysread($s, my $first, 1) or exit; print $f $first;
syswrite($s, answer('length', 1));
select(undef, undef, undef, $sleep);
while (my $r = sysread($s, my $x, 1 << 20)) {
  print $f $x; $tail = substr($tail . $x, -5);
  if ($tail eq "S\0\0\0\4") { syswrite($s, answer('?column?', 0) . m1('Z', 'I')); last }
}
close $f; select(undef, undef, undef, 0.3); exit 0;
