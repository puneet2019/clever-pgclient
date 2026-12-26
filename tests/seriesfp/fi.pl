# fi.pl LPORT DPORT: a proxy that cuts the server's answers at a message. application_name f: up to and with the first ErrorResponse, then a FATAL of its own and the end; h: the same without the FATAL; g: up to and with the first ErrorResponse and its ReadyForQuery, then FATAL, end; k: the same, without the FATAL
use strict; use IO::Socket::INET; use IO::Select; use Time::HiRes 'sleep'; $SIG{CHLD} = 'IGNORE'; $SIG{PIPE} = 'IGNORE';
my $l = IO::Socket::INET->new(LocalAddr => '127.0.0.1', LocalPort => $ARGV[0], Listen => 50, ReuseAddr => 1) or die;
sub wr { my ($h, $b) = @_; while (length $b) { my $n = syswrite($h, $b); return 0 unless $n; substr($b, 0, $n) = '' } 1 }
my $fatal = do { my $f = "SFATAL\0VFATAL\0C57P01\0Mterminating connection\0\0"; 'E' . pack('N', 4 + length $f) . $f };
while (my $c = $l->accept) { my $p = fork; if ($p) { close $c; next }
  my $s = IO::Socket::INET->new(PeerAddr => '127.0.0.1', PeerPort => $ARGV[1]) or exit; binmode $_ for $c, $s;
  my $in = ''; sysread($c, $in, 65536) or exit; my ($w) = $in =~ /application_name\0([fghk])\0/; $w //= '-'; wr($s, $in); my $lg = '';
  while ($lg !~ /Z\x00\x00\x00\x05I$/) { sysread($s, my $b, 65536) or exit; $lg .= $b; wr($c, $b) }
  my $sel = IO::Select->new($c, $s); my $buf = ''; my $seen = 0;
  while (1) { for my $h ($sel->can_read) { sysread($h, my $b, 65536) or exit;
      if ($h == $c) { wr($s, $b) or exit; next }
      if ($w eq '-') { wr($c, $b) or exit; next }
      $buf .= $b; my $o = '';
      while (length $buf >= 5) { my ($t, $n) = unpack 'aN', $buf; last if length $buf < 1 + $n; my $m = substr($buf, 0, 1 + $n, ''); $o .= $m;
        $seen = 1 if $t eq 'E'; my $end = $seen && ($w =~ /[fh]/ || $t eq 'Z');
        if ($end) { $o .= $fatal if $w =~ /[fg]/; wr($c, $o); sleep 0.05; shutdown($c, 2); shutdown($s, 1); while (sysread($s, my $z, 65536)) {} exit } }
      wr($c, $o) or exit } } }
