#!/usr/bin/perl
# gap.pl PORT CONTROL TARGET: a proxy on 127.0.0.1 before the server that listens on TARGET, for tests/pool/tend.clvr. A word on a connection to CONTROL, answered with one line:
#   pass     what comes is passed on, and what was held goes on its way
#   hold     what the server says is held from now on, on every connection
#   new      new connections are passed on from now on; what the server says on the ones that are there now stays held
#   old      the connections that are there now are passed on from now on, whatever is held; new ones are held as before
#   cancels  how many of the connections brought a cancel request
#   mute     how many of them ended before their client had sent anything
#   sent     how many times a client has sent something so far
#   silent   the connections that are there now are dropped without a word: nothing is passed on any more, and neither side is told. New ones are passed on
#   cut      the connections that are there now are closed, on both sides, the silent ones too (the server knows nothing of a client that left behind a silence)
#   count    how many connections were made so far
use strict; use warnings; use IO::Socket::INET; use IO::Select;
$SIG{PIPE} = 'IGNORE';
my ($port, $control, $target) = @ARGV;
my $L = IO::Socket::INET->new(Listen => 64, LocalAddr => '127.0.0.1', LocalPort => $port, ReuseAddr => 1) or die "bind $!";
my $K = IO::Socket::INET->new(Listen => 8, LocalAddr => '127.0.0.1', LocalPort => $control, ReuseAddr => 1) or die "bind $!";
my $sel = IO::Select->new($L, $K);
# of a socket: the other one, whether it is the client's, what is held for it, whether it is silent; the sockets of the control
my (%peer, %client, %held, %dead, %free, %keep, %spoke, %ctl);
my ($hold, $count, $sent, $cancels, $mute) = (0, 0, 0, 0, 0);
sub put { my ($s, $d) = @_; while (length $d) { my $n = syswrite($s, $d); last unless $n; $d = substr($d, $n) } }
sub gone { my $s = shift; my $p = $peer{$s}; $mute++ if !$spoke{$client{$s} ? $s : $p}; for my $x ($s, $p) { $sel->remove($x); delete $_->{$x} for (\%peer, \%client, \%held, \%dead, \%free, \%keep, \%spoke) } close $s; close $p }
sub all { return map { $_->[0] } grep { $_->[1] } map { [$_, $client{$_}] } grep { ref $peer{$_} } $sel->handles }
while (1) {
  for my $s ($sel->can_read(5)) {
    if ($s == $L) {
      my $c = $L->accept or next;
      my $t = IO::Socket::INET->new(PeerAddr => '127.0.0.1', PeerPort => $target) or do { close $c; next };
      setsockopt($_, 6, 1, 1) for $c, $t;
      ($peer{$c}, $peer{$t}, $client{$c}, $held{$c}) = ($t, $c, 1, '');
      $count++; $sel->add($c, $t); next;
    }
    if ($s == $K) { my $c = $K->accept or next; $ctl{$c} = 1; $sel->add($c); next }
    if ($ctl{$s}) {
      my $n = sysread($s, my $w, 100);
      if (!$n) { $sel->remove($s); delete $ctl{$s}; close $s; next }
      $w =~ s/\s+//g;
      if ($w eq 'pass') { $hold = 0; for my $c (all()) { put($c, $held{$c}); $held{$c} = '' } }
      elsif ($w eq 'old') { for my $c (all()) { put($c, $held{$c}); $held{$c} = ''; $free{$c} = 1 } }
      elsif ($w eq 'new') { $keep{$_} = 1 for all(); $hold = 0 }
      elsif ($w eq 'sent') { put($s, "$sent\n"); next }
      elsif ($w eq 'cancels') { put($s, "$cancels\n"); next }
      elsif ($w eq 'mute') { put($s, "$mute\n"); next }
      elsif ($w eq 'hold') { $hold = 1 }
      elsif ($w eq 'silent') { for my $c (all()) { $dead{$c} = 1; $dead{$peer{$c}} = 1 } }
      elsif ($w eq 'cut') { for my $x ($sel->handles) { gone($x) if ref $peer{$x} } }
      put($s, "$count\n"); next;
    }
    next unless $peer{$s};
    my $n = sysread($s, my $d, 65536);
    if (!$n) { if ($dead{$s}) { $sel->remove($s) } else { gone($s) } next }
    next if $dead{$s};
    if ($client{$s}) { $sent++; $spoke{$s} = 1 }
    $cancels++ if $client{$s} && $n == 16 && unpack('x4N', $d) == 80877102;
    if (!$client{$s} && ($hold || $keep{$peer{$s}}) && !$free{$peer{$s}}) { $held{$peer{$s}} .= $d } else { put($peer{$s}, $d) }
  }
}
