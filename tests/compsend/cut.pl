#!/usr/bin/perl
# cut.pl PORT SERVERPORT: between a client and the server. A message Parse that asks the catalogue for the types (learnTypes()) goes to the server alone; when it is parsed, due() of types.sql runs in a session of its own, which can alter a type
# there, and only then comes the rest. Everything else goes through as it is
use strict; use warnings; use IO::Socket::INET; use IO::Select;
$SIG{PIPE} = 'IGNORE'; $SIG{CHLD} = 'DEFAULT'; my ($port, $to) = @ARGV;
my $L = IO::Socket::INET->new(Proto => 'tcp', LocalAddr => '127.0.0.1', LocalPort => $port, ReuseAddr => 1, Listen => 16) or die "port $port: $!";
sub wr { my ($h, $d) = @_; my $o = 0; while ($o < length $d) { my $w = syswrite($h, $d, length($d) - $o, $o); return 0 unless defined $w; $o += $w } 1 }
while (1) {
  my $c = $L->accept or next; setsockopt($c, 6, 1, 1);
  my $s = IO::Socket::INET->new(PeerAddr => "127.0.0.1:$to", Proto => 'tcp') or die $!; setsockopt($s, 6, 1, 1);
  my ($b, $sel, $begun) = ('', IO::Select->new($c, $s), 0);
  CLIENT: while (1) { for my $h ($sel->can_read) { my $r = sysread($h, my $d, 65536); last CLIENT unless $r;
      if ($h == $s) { wr($c, $d); next }
      $b .= $d;
      while (1) {
        # the first message has no letter
        my $n = $begun ? (length($b) >= 5 ? 1 + unpack('N', substr $b, 1, 4) : 0) : (length($b) >= 4 ? unpack('N', $b) : 0);
        last if !$n || length($b) < $n; my $m = substr($b, 0, $n, '');
        my $cut = $begun && $m =~ /^P.*typrelid/s; $begun = 1;
        # with a Flush behind it: its answer, which the client waits for anyway, comes at once (behind a BEGIN and a Close maybe)
        wr($s, $cut ? $m . "H\0\0\0\4" : $m); next unless $cut;
        my $seen = ''; while (1) { last unless IO::Select->new($s)->can_read(2); sysread($s, my $a, 65536) or last CLIENT; wr($c, $a); $seen .= $a; last if $seen =~ /1\x00\x00\x00\x04\z/ || $seen =~ /E\x00/ }
        system('psql', '-X', '-q', '-At', '-o', '/dev/null', '-h', '127.0.0.1', '-p', $to, '-U', 'postgres', '-c', 'SELECT due()') == 0 or die 'due()' } } }
  close $c; close $s;
}
