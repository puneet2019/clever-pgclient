#!/usr/bin/perl
# gate.pl PORT SERVERPORT REALPORT DIR: stands between the client and the server (or a pooler, SERVERPORT) and alters a type between two messages of the client. A statement with /*turn:K:A[:K:A]*/ in its text says what is to
# happen in the flights behind it: in front of the message number K (from 0) the server has read all that came before, and then another session, at the server itself (REALPORT), does A:
#   d, D  another first field in p or q: dropped, and a float8 under a domain made in its place;  h  an int8 in its place again
#   i     the first field of p altered in place to that type;  j  and back
#   z     the next DISCARD PLANS of the client reaches the server as a statement that it refuses;  x  the connection ends
# /*turn-*/ ends it.
# A line in DIR/acts says whether the server took it (an ALTER that has to wait for the client's transaction gives up). DIR/wire: the messages of the client behind such a statement, each by its letter, a line for each.
use strict; use warnings; use IO::Socket::INET; use IO::Select; use Time::HiRes qw(sleep);
$SIG{CHLD} = 'IGNORE'; $SIG{PIPE} = 'IGNORE'; my ($port, $to, $real, $dir) = @ARGV;
my $L = IO::Socket::INET->new(Proto => 'tcp', LocalAddr => '127.0.0.1', LocalPort => $port, ReuseAddr => 1, Listen => 64) or die $!;
sub m1 { my ($t, $b) = @_; $t . pack('N', length($b) + 4) . $b }
sub wr { my ($s, $d) = @_; my $o = 0; while ($o < length $d) { my $w = syswrite($s, $d, length($d) - $o, $o); return 0 unless defined $w; $o += $w } 1 }
sub note { my ($f, $l) = @_; open my $h, '>>', "$dir/$f" or die; syswrite($h, "$l\n"); close $h }
sub conn { my $s = IO::Socket::INET->new(PeerAddr => "127.0.0.1:$_[0]", Proto => 'tcp') or exit; setsockopt($s, 6, 1, 1); $s }
# reads to the next ReadyForQuery: the SQLSTATE of an error, or ''
sub ready { my ($s) = @_; my ($b, $e) = ('', ''); while (1) { sysread($s, $b, 65536, length $b) or die 'the other session has ended';
    while (length $b >= 5) { my ($t, $l) = unpack('aN', $b); last if length $b < 1 + $l; my $x = substr($b, 5, $l - 4); substr($b, 0, 1 + $l) = ''; $e = $1 if $t eq 'E' && $x =~ /\0C(\w{5})/; return $e if $t eq 'Z' } } }
sub two { my ($t, $to) = @_; "ALTER TYPE $t DROP ATTRIBUTE a, DROP ATTRIBUTE b, ADD ATTRIBUTE a $to, ADD ATTRIBUTE b text" }
my %act = (d => two('p', 'df'), h => two('p', 'int8'), D => two('q', 'df'), i => 'ALTER TYPE p ALTER ATTRIBUTE a TYPE df', j => 'ALTER TYPE p ALTER ATTRIBUTE a TYPE int8');
while (1) {
  my $c = $L->accept or next; next if fork; close $L; setsockopt($c, 6, 1, 1);
  my $buf = ''; while (length $buf < 8) { exit unless sysread($c, $buf, 65536, length $buf) }
  my $s = conn($to); wr($s, $buf);
  my $other; my $spoil = 0;
  my $do = sub { my ($a) = @_; exit if $a eq 'x'; if ($a eq 'z') { $spoil = 1; return }
    unless ($other) { $other = conn($real); my $b = pack('N', 196608) . "user\0postgres\0database\0postgres\0\0"; wr($other, pack('N', length($b) + 4) . $b); ready($other);
      wr($other, m1('Q', "SET lock_timeout = 40\0")); ready($other) }
    wr($other, m1('Q', "$act{$a}\0")); my $e = ready($other); note('acts', $a . ($e eq '' ? ' done' : " $e")) };
  my ($cb, $wire, $on) = ('', '', 0); my @plan; my $armed = 0; my $nr = 0; my $sb = ''; my @next;
  my $sel = IO::Select->new($c, $s);
  # what the server says until it has been silent for some milliseconds goes to the client
  my $quiet = sub { my $q = IO::Select->new($s); while ($q->can_read(0.004)) { sysread($s, my $d, 65536) or exit; wr($c, $d) or exit } };
  while (1) { for my $h ($sel->can_read) { my $r = sysread($h, my $d, 65536); exit unless $r;
      if ($h == $s) { if ($armed) { $sb .= $d; while (length $sb >= 5) { my ($t, $l) = unpack('aN', $sb); last if length $sb < 1 + $l; substr($sb, 0, 1 + $l) = ''; if ($t eq 'Z') { $armed = 0; $on = 1; $nr = 0; @plan = @next; $sb = '' } } }
        wr($c, $d) or exit; next }
      $cb .= $d; my $at = 0; my $out = '';
      while (length($cb) >= $at + 5) { my ($t, $l) = unpack('aN', substr($cb, $at, 5)); last if length($cb) < $at + 1 + $l; my $m = substr($cb, $at, 1 + $l); $at += 1 + $l;
        if ($t eq 'P' && $m =~ m{/\*turn(-?)((?::\d+:\w)*)\*/}) { note('wire', $wire) if $on && $wire ne ''; $on = 0; $armed = $1 eq ''; $wire = ''; $sb = ''; @next = $2 eq '' ? () : split /:/, substr($2, 1) }
        if ($on) { while (@plan && $plan[0] == $nr) { wr($s, $out . ($wire =~ /(^|S)$/ ? '' : m1('H', ''))); $out = ''; $quiet->(); $do->($plan[1]); splice @plan, 0, 2 } $nr++; $wire .= $t; $spoil = 0 if $spoil && $m =~ s/DISCARD PLANS/DISCARD PLANZ/ }
        $out .= $m }
      $cb = substr($cb, $at); wr($s, $out) or exit } } }
