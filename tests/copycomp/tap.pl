#!/usr/bin/perl
# tap.pl PORT SERVERPORT FILE [END]: hands all on, and writes down the messages of the client: each by its letter, a Parse with what it is for, several CopyData on end as one.
# A statement SELECT 'mark NAME' begins a new line with that name; it is not written down itself
# END: the session ends at the first error 22012 or 08P01, before its ReadyForQuery. fatal: a FATAL 57P01 behind the error; gone: nothing behind it; crash: in the place of the error the FATAL of a PgBouncer that lost its server
use strict; use warnings; use IO::Socket::INET; use IO::Select;
$SIG{PIPE} = 'IGNORE'; $SIG{CHLD} = 'IGNORE'; my ($port, $to, $file, $how) = @ARGV; $how //= '';
my $L = IO::Socket::INET->new(Proto => 'tcp', LocalAddr => '127.0.0.1', LocalPort => $port, ReuseAddr => 1, Listen => 16) or die "port $port: $!";
sub wr { my ($h, $d) = @_; my $o = 0; while ($o < length $d) { my $w = syswrite($h, $d, length($d) - $o, $o); return 0 unless defined $w; $o += $w } 1 }
sub what { my ($sql) = @_; return 'types' if $sql =~ /^SELECT FROM \(SELECT\) x/; return 'last' if $sql =~ /^SELECT FROM pg_catalog\.pg_attribute/; return 'before' if $sql =~ /^SELECT FROM \(SELECT \(/; return $1 if $sql =~ /^(\w+)/; '?' }
# the last words to the client; what it still sends is read, so that nothing of them is lost with a reset
sub over { my ($c, $d) = @_; wr($c, $d); shutdown $c, 1; my $sel = IO::Select->new($c); while ($sel->can_read(5)) { last unless sysread $c, my $x, 65536 } exit }
my $FATAL = "SFATAL\0VFATAL\0C57P01\0Mterminating connection\0\0"; my $CRASH = "SFATAL\0C08P01\0Mserver conn crashed?\0\0"; my $held = '';
# the answers of the server, message by message, up to the error
sub ends { my ($c) = @_; my $on = ''; while (length $held >= 5) { my $l = 1 + unpack 'N', substr $held, 1, 4; last if length $held < $l; my $m = substr $held, 0, $l, '';
    if ($m !~ /^E.*\0C(?:22012|08P01)\0/s) { $on .= $m; next } over($c, $on . ($how eq 'crash' ? '' : $m) . ($how eq 'gone' ? '' : join '', map { 'E' . pack('N', 4 + length) . $_ } $how eq 'crash' ? $CRASH : $FATAL)) } wr($c, $on) if length $on }
while (1) {
  my $c = $L->accept or next; next if fork; close $L; setsockopt($c, 6, 1, 1);
  my $s = IO::Socket::INET->new(PeerAddr => "127.0.0.1:$to", Proto => 'tcp') or exit; setsockopt($s, 6, 1, 1);
  my $b = ''; while (length $b < 4 || length $b < unpack('N', $b)) { exit unless sysread($c, $b, 65536, length $b) } wr($s, $b); $b = '';
  my ($line, $name, $skip) = ('', '', 0);
  my $end = sub { return if $name eq ''; open my $h, '>>', $file or die; syswrite $h, "$name: $line\n"; close $h; $line = '' };
  my $sel = IO::Select->new($c, $s);
  while (1) { for my $h ($sel->can_read) { my $r = sysread($h, my $d, 65536); if (!$r) { $end->(); exit }
      if ($h == $s) { if ($how ne '') { $held .= $d; ends($c); next } wr($c, $d); next }
      $b .= $d;
      while (length $b >= 5) { my ($t, $l) = unpack('aN', $b); last if length $b < 1 + $l; my $m = substr($b, 5, $l - 4); substr($b, 0, 1 + $l) = '';
        if ($t eq 'P') { my (undef, $sql) = split /\0/, $m; if ($sql =~ /^SELECT 'mark (.*)'$/) { $end->(); ($name, $skip) = ($1, 1); next } $line .= ($line eq '' ? '' : ' ') . 'P(' . what($sql) . ')'; next }
        if ($skip) { $skip = 0 if $t eq 'S'; next }
        next if $t eq 'd' && $line =~ /d$/; $line .= ($line =~ /(^|\))$/ ? '' : ' ') x ($t eq 'd') . $t }
      wr($s, $d) } }
}
