# dr.pl LPORT DPORT: a proxy that ends the connection after the K-th DataRow. application_name dK: exactly at the end of that message; eK: with 3 bytes of the next message behind it; anything else is forwarded
use strict; use IO::Socket::INET; use IO::Select; use Time::HiRes 'sleep'; $SIG{CHLD} = 'IGNORE'; $SIG{PIPE} = 'IGNORE';
my $l = IO::Socket::INET->new(LocalAddr => '127.0.0.1', LocalPort => $ARGV[0], Listen => 100, ReuseAddr => 1) or die;
sub wr { my ($h, $b) = @_; while (length $b) { my $n = syswrite($h, $b); return 0 unless $n; substr($b, 0, $n) = '' } 1 }
while (my $c = $l->accept) { my $p = fork; if ($p) { close $c; next }
  my $s = IO::Socket::INET->new(PeerAddr => '127.0.0.1', PeerPort => $ARGV[1]) or exit; binmode $_ for $c, $s;
  my $in = ''; sysread($c, $in, 65536) or exit; my ($w, $k) = $in =~ /application_name\0([de])(\d+)\0/; wr($s, $in); my $lg = '';
  while ($lg !~ /Z\x00\x00\x00\x05I$/) { sysread($s, my $b, 65536) or exit; $lg .= $b; wr($c, $b) }
  my $sel = IO::Select->new($c, $s); my ($buf, $rows) = ('', 0);
  while (1) { for my $h ($sel->can_read) { sysread($h, my $b, 65536) or exit;
      if ($h == $c) { wr($s, $b) or exit; next }
      if (!defined $w) { wr($c, $b) or exit; next }
      $buf .= $b; my $o = '';
      while (length $buf >= 5) { my ($t, $n) = unpack 'aN', $buf; last if length $buf < 1 + $n; $o .= substr($buf, 0, 1 + $n, ''); $rows++ if $t eq 'D';
        if ($t eq 'D' && $rows == $k) { $o .= substr($buf, 0, 3) if $w eq 'e'; wr($c, $o); sleep 0.03; shutdown($c, 2); shutdown($s, 1); while (sysread($s, my $z, 65536)) {} exit } }
      wr($c, $o) or exit } } }
