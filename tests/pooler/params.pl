#!/usr/bin/perl
# params.pl PORT [DATABASE]: connects as postgres to the pooler (trust), reads until ReadyForQuery and prints the ParameterStatus messages it was sent
use strict; use warnings; use IO::Socket::INET;
my $s = IO::Socket::INET->new(PeerAddr => '127.0.0.1', PeerPort => $ARGV[0], Timeout => 5) or die "connect $!";
my $b = pack('N', 196608) . "user\0postgres\0database\0" . ($ARGV[1] // 'postgres') . "\0\0";
syswrite($s, pack('N', length($b) + 4) . $b);
my $buf = '';
while (1) {
  my $r = sysread($s, my $x, 65536) or last; $buf .= $x;
  while (length($buf) >= 5) {
    my ($t, $l) = unpack('aN', $buf); last if length($buf) < $l + 1;
    my $body = substr($buf, 5, $l - 4); $buf = substr($buf, $l + 1);
    if ($t eq 'S') { my ($k, $v) = split /\0/, $body; print "$k=$v\n" }
    if ($t eq 'Z') { exit 0 }
    if ($t eq 'E') { print "error: $body\n"; exit 1 }
  }
}
