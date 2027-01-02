#!/usr/bin/perl
# keep.pl PORT SERVERPORT: a pooler that says nothing of itself. It has one connection to the server, gives it to one client after the other, and answers each login with the bytes of the first one: so the next client
# hears the number of the server's own process, and finds the session as the one before has left it
use strict; use warnings; use IO::Socket::INET; use IO::Select;
$SIG{PIPE} = 'IGNORE'; my ($port, $to) = @ARGV; my ($s, $login) = (undef, '');
my $L = IO::Socket::INET->new(Proto => 'tcp', LocalAddr => '127.0.0.1', LocalPort => $port, ReuseAddr => 1, Listen => 16) or die "port $port: $!";
sub wr { my ($h, $d) = @_; my $o = 0; while ($o < length $d) { my $w = syswrite($h, $d, length($d) - $o, $o); return 0 unless defined $w; $o += $w } 1 }
while (1) {
  my $c = $L->accept or next; setsockopt($c, 6, 1, 1);
  # the first message of a client has no letter: its length, and the rest
  my $b = ''; while (length $b < 4 || length $b < unpack('N', $b)) { last unless sysread($c, $b, 65536, length $b) }
  next if length $b < 8;
  if (!$s) {
    $s = IO::Socket::INET->new(PeerAddr => "127.0.0.1:$to", Proto => 'tcp') or die $!; setsockopt($s, 6, 1, 1); wr($s, $b);
    my $at = 0; my $last = '';
    while ($last ne 'Z') { sysread($s, $login, 65536, length $login) or die 'no login'; while (length($login) >= $at + 5) { my ($t, $l) = unpack('aN', substr($login, $at, 5)); last if length($login) < $at + 1 + $l; $last = $t; $at += 1 + $l } }
  }
  wr($c, $login); $b = '';
  my $sel = IO::Select->new($c, $s);
  CLIENT: while (1) { for my $h ($sel->can_read) { my $r = sysread($h, my $d, 65536);
      if ($h == $s) { exit unless $r; wr($c, $d); next }
      last CLIENT unless $r;
      # a client that says good-bye leaves the session where it is
      $b .= $d; my $at = 0; my $bye = 0;
      while (length($b) >= $at + 5) { my ($t, $l) = unpack('aN', substr($b, $at, 5)); last if length($b) < $at + 1 + $l; if ($t eq 'X') { $bye = 1; last } $at += 1 + $l }
      wr($s, substr($b, 0, $at)); $b = substr($b, $at); last CLIENT if $bye } }
  close $c;
}
