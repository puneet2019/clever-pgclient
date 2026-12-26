#!/usr/bin/perl
# srvn.pl PORT MODE ROWS: a scripted server whose LISTENING socket is made to look like a real network before listen(): TCP_MAXSEG 536 and buffers of 4096 (receive and send: the server's own sends block when the client does not read). On the loopback the
# segment size is about 64 KB, so the client's send buffer starts at megabytes and 98 KB of requests never block a send; here the buffer is small and a send does block.
# Rows are 1,000 bytes. The server answers like PostgreSQL: it reads nothing while it writes an answer.
#   hold ROWS    the first Execute is answered with ROWS rows, written before anything more is read; while its write is blocked the server samples /proc/net/tcp (the client's send queue
#                and its own receive queue) and prints "blocked: ..." at the end. The other statements get an empty answer.
#   fatal ROWS   the first Execute: the server reads nothing for 0.4 s (the client's send is blocked by then), writes ROWS rows and a FATAL and closes at once.
#   quiet ROWS   every Execute is answered with ROWS rows, written in full before the next request is read.
#   late ROWS S  like hold, then the server reads nothing for S seconds more (a rest of the client's piece waits that long) and goes on as quiet with no rows.
#   kill ROWS S  the first Execute is answered with ROWS rows, the server reads nothing for S seconds and closes the connection.
use strict; use warnings; use Socket; use IO::Select; use Time::HiRes qw(time sleep); use Fcntl;
$| = 1; $SIG{PIPE} = 'IGNORE'; $SIG{CHLD} = 'IGNORE';
my ($port, $mode, $rows, $secs) = @ARGV;
socket(my $L, PF_INET, SOCK_STREAM, 0) or die; setsockopt($L, SOL_SOCKET, SO_REUSEADDR, 1);
setsockopt($L, 6, 2, 536) or die "maxseg $!"; setsockopt($L, SOL_SOCKET, SO_RCVBUF, 4096) or die "rcvbuf $!"; setsockopt($L, SOL_SOCKET, SO_SNDBUF, 4096) or die "sndbuf $!";
bind($L, sockaddr_in($port, inet_aton('127.0.0.1'))) or die "bind $!"; listen($L, 8);
sub m1 { my ($t, $b) = @_; $t . pack('N', length($b) + 4) . $b }
my $LOGIN = m1('R', pack('N', 0)) . m1('S', "client_encoding\0UTF8\0") . m1('K', pack('NN', 1, 2)) . m1('Z', 'I');
my $T = m1('T', pack('n', 1) . "x\0" . pack('NnNnNn', 0, 0, 25, 65535, 4294967295, 0));
my $row = m1('D', pack('nN', 1, 1000) . ('x' x 1000));
my $hex = sprintf('%04X', $port);
# the client's send queue and the server's own receive queue, from /proc/net/tcp
sub queues { my ($ctx, $srx) = (0, 0);
  open(my $f, '<', '/proc/net/tcp') or return (0, 0); <$f>;
  while (<$f>) { my @c = split ' '; my ($lp) = $c[1] =~ /:(\w+)$/; my ($rp) = $c[2] =~ /:(\w+)$/; my ($tx, $rx) = split /:/, $c[4];
    if ($rp eq $hex) { $ctx = hex($tx) if hex($tx) > $ctx } elsif ($lp eq $hex) { $srx = hex($rx) if hex($rx) > $srx } }
  ($ctx, $srx) }
while (1) {
  accept(my $s, $L) or next; if (fork) { close $s; next } close $L;
  my $rdn = sub { my $n = shift; my $b = ''; while (length($b) < $n) { my $r = sysread($s, $b, $n - length($b), length $b); exit unless $r } $b };
  my ($samples, $maxtx, $maxrx) = (0, 0, 0);
  # a write that never blocks the process for good: it samples the queues each 50 ms that it waits
  my $wr = sub { my $b = shift; my $o = 0; my $fl = fcntl($s, F_GETFL, 0); fcntl($s, F_SETFL, $fl | O_NONBLOCK);
    while ($o < length $b) { my $r = syswrite($s, $b, length($b) - $o, $o);
      if (defined $r) { $o += $r } else { my $w = IO::Select->new($s); if (!$w->can_write(0.05)) { my ($t, $x) = queues(); $samples++; $maxtx = $t if $t > $maxtx; $maxrx = $x if $x > $maxrx } } }
    fcntl($s, F_SETFL, $fl) };
  my $h = $rdn->(4); $rdn->(unpack('N', $h) - 4); $wr->($LOGIN);
  my $ex = 0;
  while (1) {
    my $hd = $rdn->(5); my ($t, $l) = unpack('aN', $hd); my $b = $l > 4 ? $rdn->($l - 4) : '';
    exit if $t eq 'X';
    if ($t eq 'P') { $wr->(m1('1', '')) }
    elsif ($t eq 'B') { $wr->(m1('2', '')) }
    elsif ($t eq 'D') { $wr->((substr($b, 0, 1) eq 'S' ? m1('t', pack('n', 0)) : '') . $T) }
    elsif ($t eq 'E') {
      my $first = $ex++ == 0;
      if ($mode eq 'fatal' && $first) {
        sleep 0.4; my $all = $row x $rows . m1('E', "SFATAL\0VFATAL\0C57P01\0Mterminating connection due to administrator command\0\0");
        # in one write, and the connection closed at once: the client's unread requests make it a reset
        my $r = syswrite($s, $all); exit
      }
      my $n = ($mode eq 'quiet' || $first) ? $rows : 0;
      for (my $i = 0; $i < $n; $i += 50) { my $k = $n - $i < 50 ? $n - $i : 50; $wr->($row x $k) }
      $wr->(m1('C', "SELECT $n\0"));
      if (($mode eq 'late' || $mode eq 'kill') && $first) { sleep $secs; exit if $mode eq 'kill' }
      if ($mode eq 'hold' && $first) { my ($t2, $x2) = queues(); $maxtx = $t2 if $t2 > $maxtx; $maxrx = $x2 if $x2 > $maxrx; print "blocked: samples $samples, the client's send queue at most $maxtx bytes, the server's receive queue at most $maxrx\n" }
    }
    elsif ($t eq 'S') { $wr->(m1('Z', 'I')) }
    elsif ($t eq 'H') { }
    else { }
  }
}
