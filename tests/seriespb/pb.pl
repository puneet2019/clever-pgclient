#!/usr/bin/perl
# pb.pl LPORT DPORT: a proxy; the connection named zN: the client's first flight is forwarded, SIGINT (what pg_cancel_backend sends) goes to its backend about N quarter-microseconds later, the server gets
# (named yN: afterwards the proxy only forwards) time to finish, nothing of its answers reaches the client, both sides are closed
use strict; use warnings; use IO::Socket::INET; use IO::Select; use Time::HiRes qw(time sleep); $SIG{CHLD} = 'IGNORE'; $SIG{PIPE} = 'IGNORE'; my ($lp, $dp) = @ARGV;
my $L = IO::Socket::INET->new(LocalAddr => '127.0.0.1', LocalPort => $lp, Listen => 64, ReuseAddr => 1) or die;
while (1) { my $c = $L->accept or next; if (fork) { close $c; next } close $L; my $s = IO::Socket::INET->new(PeerAddr => '127.0.0.1', PeerPort => $dp) or exit; setsockopt($_, 6, 1, 1) for $c, $s;
  my $in = ''; sysread($c, $in, 65536); my ($w, $k) = $in =~ /application_name\0([zy])(\d+)\0/; syswrite($s, $in); my $lg = '';
  while ($lg !~ /Z\x00\x00\x00\x05I$/) { sysread($s, my $b, 65536) or exit; $lg .= $b; syswrite($c, $b) } my $pid = unpack('N', $1) if $lg =~ /K\0\0\0\x0c(....)/s;
  sysread($c, my $f, 65536) or exit; syswrite($s, $f); my $t = time + ($k // 0) * 0.25e-6; 1 while time < $t; kill 'INT', $pid; if ($w ne 'y') { sleep 0.004; exit } my $e = IO::Select->new($c, $s);
  while (1) { for my $h ($e->can_read) { sysread($h, my $b, 65536) or exit; syswrite($h == $c ? $s : $c, $b) } } }
