#!/usr/bin/perl
# px.pl PORT DPORT FILE: a proxy that decides what becomes of a cancel. The session's application_name says it (a letter); every cancel request leaves the line `LETTER` in FILE.
#   p  passes it on, and closes when the server has closed
#   d  the same, 1.5 s late: the statement that it was meant for is over by then
#   h  keeps it, and never closes: no answer comes
#   o  drops it and closes in order, as a pooler does that has no room
#   r  drops it and resets the connection
# PORT + 1 to PORT + 6 take ONE session each and stop listening then: no connection for a cancel can be made.
use strict; use warnings; use IO::Socket::INET; use IO::Select; use Socket; use Time::HiRes qw(sleep);
$SIG{CHLD} = 'IGNORE'; $SIG{PIPE} = 'IGNORE'; my ($port, $dport, $file) = @ARGV;
sub lis { IO::Socket::INET->new(LocalAddr => '127.0.0.1', LocalPort => $_[0], Listen => 64, ReuseAddr => 1) or die "listen $_[0] $!" }
sub wr { my ($s, $d) = @_; my $o = 0; while ($o < length $d) { my $w = syswrite($s, $d, length($d) - $o, $o); exit unless defined $w; $o += $w } }
my %of; my @L = map { lis($port + $_) } 1 .. 6; unshift @L, lis($port); my $main = $L[0]; my $sel = IO::Select->new(@L);
while (1) { for my $l ($sel->can_read) { my $c = $l->accept or next; my $one = $l != $main;
    if (fork) { close $c; if ($one) { $sel->remove($l); close $l } next }
    close $_ for @L; setsockopt($c, 6, 1, 1); my $in = ''; while (length $in < 8) { sysread($c, $in, 65536, length $in) or exit }
    if (unpack('N', substr($in, 4, 4)) == 80877102) { my $pid = unpack('N', substr($in, 8, 4)); open my $h, '<', "$file.$pid" or exit; my $m = <$h>; close $h;
      open $h, '>>', $file or die; syswrite $h, "$m\n"; close $h;
      if ($m eq 'h') { sleep 3600; exit } exit if $m eq 'o'; if ($m eq 'r') { setsockopt($c, SOL_SOCKET, SO_LINGER, pack('ii', 1, 0)); exit }
      sleep 1.5 if $m eq 'd'; my $s = IO::Socket::INET->new(PeerAddr => '127.0.0.1', PeerPort => $dport) or exit; wr($s, $in); sysread($s, my $b, 1); exit }
    my ($m) = $in =~ /application_name\0(.)\0/; $m //= 'p'; my $s = IO::Socket::INET->new(PeerAddr => '127.0.0.1', PeerPort => $dport) or exit; setsockopt($s, 6, 1, 1); wr($s, $in); my $lg = '';
    my $two = IO::Select->new($c, $s);
    while (1) { for my $f ($two->can_read) { my $b; sysread($f, $b, 65536) or exit;
        if ($f == $s && defined $lg) { $lg .= $b; if ($lg =~ /K\0\0\0\x0c(....)/s) { open my $h, '>', "$file." . unpack('N', $1) or die; print $h $m; close $h; $lg = undef } }
        wr($f == $s ? $c : $s, $b) } } } }
