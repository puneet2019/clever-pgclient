# tests/susp/hold.pl PROXY TARGET CTL: a proxy to PostgreSQL on TARGET whose cancel connections end only when the program says so; no time is measured anywhere.
# CTL is a connection of the program: it is told `r` when a CancelRequest has been passed on; it says `x`; when `x` was read AND the server has closed the cancel connection,
# the client side of that connection is closed, and then the program is told `c`.
use strict; use IO::Socket::INET;
my ($pp, $tp, $cp) = @ARGV;
my $l = IO::Socket::INET->new(LocalAddr => '127.0.0.1', LocalPort => $pp, Listen => 50, ReuseAddr => 1) or die "$!";
my $k = IO::Socket::INET->new(LocalAddr => '127.0.0.1', LocalPort => $cp, Listen => 5, ReuseAddr => 1) or die "$!";
$SIG{PIPE} = 'IGNORE';
my ($ctl, $go, $held) = (undef, 0, undef);
my (%fh, %peer, %fresh, %cancel);
sub all { my ($s, $b) = @_; my $o = 0; while ($o < length $b) { my $w = syswrite($s, $b, length($b) - $o, $o); return unless $w; $o += $w } }
sub release { if ($go && $held) { close $held; $held = undef; $go = 0; all($ctl, 'c') } }
while (1) {
  my $r = ''; vec($r, fileno($_), 1) = 1 for $l, $k, ($ctl ? $ctl : ()), values %fh;
  select($r, undef, undef, undef);
  my @ready = grep { vec($r, $_, 1) } keys %fh;
  my ($nl, $nk, $nc) = (vec($r, fileno($l), 1), vec($r, fileno($k), 1), $ctl ? vec($r, fileno($ctl), 1) : 0);
  if ($nc) { my $n = sysread($ctl, my $b, 64); if (!$n) { close $ctl; $ctl = undef; $go = 0 } elsif ($b =~ /x/) { $go = 1; release() } }
  for my $f (@ready) {
    next unless $fh{$f};
    my $n = sysread($fh{$f}, my $b, 65536);
    my $p = $peer{$f};
    if (!$n) {
      if ($cancel{$f}) { $held = $fh{$p}; close $fh{$f}; delete $fh{$f}; delete $fh{$p}; delete $cancel{$f}; release(); next }
      close $fh{$f}; close $fh{$p} if $fh{$p}; delete $fh{$f}; delete $fh{$p}; next;
    }
    all($fh{$p}, $b);
    if (delete $fresh{$f}) { if ($n >= 8 && unpack('N', substr($b, 4, 4)) == 80877102) { $cancel{$p} = 1; all($ctl, 'r') if $ctl } }
  }
  if ($nl) { my $c = $l->accept; my $s = IO::Socket::INET->new(PeerAddr => '127.0.0.1', PeerPort => $tp) or die; my ($a, $b) = (fileno($c), fileno($s)); $fh{$a} = $c; $fh{$b} = $s; $peer{$a} = $b; $peer{$b} = $a; $fresh{$a} = 1; delete $fresh{$b}; delete $cancel{$a}; delete $cancel{$b} }
  if ($nk) { $ctl = $k->accept }
}
