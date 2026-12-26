#!/usr/bin/perl
# px.pl LPORT DPORT: a proxy . By application_name: xK: the K-th "BEGIN\0" that the client sends is changed to "BEGIN\0" with an X
# ("BEGIX\0": the server answers a syntax error: a BEGIN that fails, deterministic); wK: K bytes of the client after the login go to the server, the rest is not read; for 60 ms the server's answers still reach the client, then both
# sides are closed; anything else is forwarded. The change: the original wrote with a blocking syswrite while it read from only one side: with a client that sent more while the server was writing a large answer (SELECT repeat('x',
# 3000000)) neither side could go on (the proxy blocked in a write to the server, the server in a write to the proxy) and a session stayed for ever (the walker's "the session is still there"; found by looking at the processes).
# Now both sockets are non-blocking and every direction has a buffer that is written when the socket takes it.
use strict; use warnings; use IO::Socket::INET; use IO::Select; use Time::HiRes qw(time sleep); $SIG{CHLD} = 'IGNORE'; $SIG{PIPE} = 'IGNORE'; my ($lp, $dp) = @ARGV;
sub wr { my ($s, $d) = @_; my $o = 0; while ($o < length $d) { my $w = syswrite($s, $d, length($d) - $o, $o); return 0 unless defined $w; $o += $w } 1 }
my $L = IO::Socket::INET->new(LocalAddr => '127.0.0.1', LocalPort => $lp, Listen => 128, ReuseAddr => 1) or die;
while (1) { my $c = $L->accept or next; if (fork) { close $c; next } close $L; my $s = IO::Socket::INET->new(PeerAddr => '127.0.0.1', PeerPort => $dp) or exit; setsockopt($_, 6, 1, 1) for $c, $s;
  my $in = ''; sysread($c, $in, 65536) or exit; my ($w, $k) = $in =~ /application_name\0([xw])(\d+)\0/; $w //= '-'; wr($s, $in) or exit; my $lg = '';
  while ($lg !~ /Z\x00\x00\x00\x05I$/) { sysread($s, my $b, 65536) or exit; $lg .= $b; wr($c, $b) or exit }
  $_->blocking(0) for $c, $s;
  my $rs = IO::Select->new($c, $s); my $ws = IO::Select->new(); my %buf = ($c => '', $s => ''); my ($up, $nb, $end) = (0, 0, 0);
  while (1) { my $to = $end ? $end - time : undef; exit if defined $to && $to <= 0;
    my ($rd, $wd) = IO::Select->select($rs, $ws, undef, $to); next unless $rd || $wd;
    for my $h (@{ $wd || [] }) { my $n = syswrite($h, $buf{$h}); if (!defined $n) { exit unless $!{EAGAIN} || $!{EWOULDBLOCK}; next } substr($buf{$h}, 0, $n) = ''; $ws->remove($h) unless length $buf{$h} }
    for my $h (@{ $rd || [] }) { my $b; my $n = sysread($h, $b, 65536); if (!defined $n) { next if $!{EAGAIN} || $!{EWOULDBLOCK}; exit } exit unless $n;
      if ($h == $c) {
        if ($w eq 'x') { my $o = -1; while (($o = index($b, "BEGIN\0", $o + 1)) >= 0) { substr($b, $o, 6) = "BEGIX\0" if ++$nb == $k } }
        if ($w eq 'w' && $up + $n >= $k) { $b = substr($b, 0, $k - $up); $rs->remove($c); $end = time + 0.06 }
        $up += $n; $buf{$s} .= $b; $ws->add($s) if length $buf{$s};
      } else { $buf{$c} .= $b; $ws->add($c) if length $buf{$c} } } } }
