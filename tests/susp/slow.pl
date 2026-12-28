# tests/susp/slow.pl LISTEN TARGET: passes a session on to the PostgreSQL server on TARGET (127.0.0.1); once, after 200 KB from the client, it reads nothing from the client for 2.5 s (a server that stops reading).
# A CancelRequest is passed on at once, and its connection is closed 1.5 s after the server closed it (the connection of a cancel that ends late).
use strict; use IO::Socket::INET; use Time::HiRes qw(sleep);
my ($lp, $tp) = @ARGV;
my $l = IO::Socket::INET->new(LocalAddr => '127.0.0.1', LocalPort => $lp, Listen => 50, ReuseAddr => 1) or die "$!";
$SIG{CHLD} = 'IGNORE'; $SIG{PIPE} = 'IGNORE';
while (my $c = $l->accept) {
  if (my $p = fork) { close $c; next }
  close $l;
  my $s = IO::Socket::INET->new(PeerAddr => '127.0.0.1', PeerPort => $tp) or exit 1;
  my ($seen, $stopped, $cancel, $first) = (0, 0, 0, 1);
  while (1) {
    my $r = ''; vec($r, fileno($c), 1) = 1; vec($r, fileno($s), 1) = 1;
    select($r, undef, undef, undef);
    if (vec($r, fileno($s), 1)) {
      my $n = sysread($s, my $b, 65536);
      if (!$n) { sleep(1.5) if $cancel; exit 0 }
      my $o = 0; while ($o < $n) { my $w = syswrite($c, $b, $n - $o, $o); exit 0 unless $w; $o += $w }
    }
    if (vec($r, fileno($c), 1)) {
      my $n = sysread($c, my $b, 65536);
      exit 0 unless $n;
      if ($first && $n >= 8) { $first = 0; $cancel = unpack('N', substr($b, 4, 4)) == 80877102 }
      my $o = 0; while ($o < $n) { my $w = syswrite($s, $b, $n - $o, $o); exit 0 unless $w; $o += $w }
      $seen += $n;
      if ($seen > 200000 && !$stopped) { $stopped = 1; sleep(2.5) }
    }
  }
}
