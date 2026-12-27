#!/usr/bin/perl
# srv.pl PORT: a scripted server for tests/notices (mode login): it reads the startup message, sends AuthenticationOk, a ParameterStatus, BackendKeyData, then three NoticeResponse messages ("login notice 1" to 3), then
# ReadyForQuery, and reads until the client ends. One connection, then it exits (a probe of waitport.sh is ignored).
use strict; use warnings; use Socket; $| = 1; $SIG{PIPE} = 'IGNORE';
my ($port) = @ARGV;
socket(my $L, PF_INET, SOCK_STREAM, 0) or die; setsockopt($L, SOL_SOCKET, SO_REUSEADDR, 1); bind($L, sockaddr_in($port, inet_aton('127.0.0.1'))) or die "bind $!"; listen($L, 4);
sub m1 { my ($t, $b) = @_; $t . pack('N', length($b) + 4) . $b }
my ($s, $pb);
while (1) { accept($s, $L) or die; $pb = ''; last if sysread($s, $pb, 4, 0); close $s }
my $l = unpack('N', $pb) - 4; my $got = ''; while (length($got) < $l) { sysread($s, $got, $l - length($got), length $got) or exit }
my $out = m1('R', pack('N', 0)) . m1('S', "client_encoding\0UTF8\0") . m1('K', pack('NN', 77, 0x89ABCDEF));
for my $i (1 .. 3) { $out .= m1('N', "SNOTICE\0VNOTICE\0C01000\0Mlogin notice $i\0\0") }
syswrite($s, $out . m1('Z', 'I'));
1 while sysread($s, my $x, 65536);
exit 0;
