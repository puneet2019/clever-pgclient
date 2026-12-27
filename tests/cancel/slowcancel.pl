#!/usr/bin/perl
# slowcancel.pl PORT SERVERPORT MS: a proxy that passes every connection on to the real server and holds only a CancelRequest for MS milliseconds before it passes that on: the series that the limit strikes goes on
# in the server while the request is on its way, so the cancel finds the server at a later statement than the first one that the client has no answer to. A connection ends when either side ends.
use strict; use warnings; use IO::Socket::INET; use IO::Select; use Time::HiRes qw(sleep);
my ($port, $sp, $ms) = @ARGV;
$SIG{CHLD} = 'IGNORE'; $SIG{PIPE} = 'IGNORE';
my $l = IO::Socket::INET->new(LocalAddr => '127.0.0.1', LocalPort => $port, Proto => 'tcp', Listen => 20, ReuseAddr => 1) or die "listen $!";
while (my $c = $l->accept) {
  my $p = fork;
  if ($p) { close $c; next }
  close $l;
  my $b = '';
  while (length $b < 8) { sysread($c, $b, 8 - length $b, length $b) or exit }
  sleep($ms / 1000) if (unpack('NN', $b))[1] == 80877102;
  my $s = IO::Socket::INET->new(PeerAddr => '127.0.0.1', PeerPort => $sp, Proto => 'tcp') or die;
  syswrite($s, $b);
  my $sel = IO::Select->new($c, $s);
  while (1) {
    for my $r ($sel->can_read) {
      my $z;
      sysread($r, $z, 65536) or exit;
      my $o = $r == $c ? $s : $c;
      my $at = 0;
      while ($at < length $z) { $at += syswrite($o, $z, length($z) - $at, $at) || exit }
    }
  }
}
