#!/usr/bin/perl
# The rq5.pl : rq.pl with the receive buffer and the segment size of the listening socket as arguments (rq5.pl PORT MODE MB RCVBUF MSS; 0: the system's) and the
# first read of 8 KB, like PostgreSQL. It is the server of the mode `hold` of tests/seriesrq.sh.
# rq.pl PORT MODE MB: a server whose first statement gives MB megabytes of rows. MODE count: it reads all the time and prints how many bytes of requests came before the first statement
# ended; hold: like PostgreSQL it reads nothing while it sends the rows, over a link with a small segment size and a small receive buffer (loopback's huge send buffer would hide the
# effect); mute: it answers nothing for 1.5 s, prints the bytes that came, then ends.
use strict; use warnings; use Socket; use IO::Select; use Time::HiRes qw(time);
$| = 1; $SIG{PIPE} = 'IGNORE'; $SIG{CHLD} = 'IGNORE';
my ($port, $mode, $mb) = @ARGV;
socket(my $L, PF_INET, SOCK_STREAM, 0) or die; setsockopt($L, SOL_SOCKET, SO_REUSEADDR, 1);
my ($rb, $mss) = map { ($_ // 0) + 0 } @ARGV[3, 4]; if ($rb) { setsockopt($L, SOL_SOCKET, SO_RCVBUF, $rb) or die } if ($mss) { setsockopt($L, 6, 2, $mss) or die }
bind($L, sockaddr_in($port, inet_aton('127.0.0.1'))) or die "bind $!"; listen($L, 8);
sub m1 { my ($t, $b) = @_; $t . pack('N', length($b) + 4) . $b }
my $LOGIN = m1('R', pack('N', 0)) . m1('S', "client_encoding\0UTF8\0") . m1('K', pack('NN', 1, 2)) . m1('Z', 'I');
my $T = m1('T', pack('n', 1) . "x\0" . pack('NnNnNn', 0, 0, 25, 65535, 4294967295, 0));
my $row = m1('D', pack('nN', 1, 1000) . ('x' x 1000));
while (1) {
  accept(my $s, $L) or next; if (fork) { close $s; next } close $L;
  my $rdn = sub { my $n = shift; my $b = ''; while (length($b) < $n) { my $r = sysread($s, $b, $n - length($b), length $b); exit unless $r } $b };
  my $wr = sub { my $b = shift; my $o = 0; while ($o < length $b) { my $r = syswrite($s, $b, length($b) - $o, $o); exit unless $r; $o += $r } };
  my $h = $rdn->(4); $rdn->(unpack('N', $h) - 4); $wr->($LOGIN);
  my $in = ''; my $sel = IO::Select->new($s);
  sysread($s, $in, 8192, length $in) or exit;
  if ($mode eq 'mute') { my $e = time + 1.5; while (time < $e) { if ($sel->can_read(0.05)) { sysread($s, $in, 1 << 20, length $in) or last } } print "mute: ", length($in), " bytes came unanswered\n"; exit }
  my ($ex, $o) = (0, '');
  while (1) {
    while (length($in) < 5 || length($in) < 1 + unpack('N', substr($in, 1, 4))) { if (length $o) { $wr->($o); $o = '' } sysread($s, $in, 1 << 20, length $in) or exit }
    my $l = unpack('N', substr($in, 1, 4)); my $t = substr($in, 0, 1); my $b = substr($in, 5, $l - 4); substr($in, 0, $l + 1) = '';
    exit if $t eq 'X';
    if ($t eq 'E' && !$ex) { $wr->($o); $o = '';
  my $max = 0;
  for my $k (1 .. $mb * 16) {
    $wr->($row x 64);
    if ($mode eq 'count') { while ($sel->can_read(0)) { sysread($s, $in, 1 << 20, length $in) or exit } }
  }
  print "$mode: ", length($in), " bytes of requests came before the end of the first statement\n";
    }
    if ($t eq 'E') { $o .= m1('C', "SELECT " . ($ex ? 0 : $mb * 1024) . "\0"); $ex++ }
    elsif ($t eq 'S') { $o .= m1('Z', 'I') }
    elsif ($t eq 'H') { $wr->($o) if length $o; $o = '' }
    else { $o .= $t eq 'P' ? m1('1', '') : $t eq 'B' ? m1('2', '') : $t eq 'D' ? (substr($b, 0, 1) eq 'S' ? m1('t', pack('n', 0)) : '') . $T : '' }
  }
}
