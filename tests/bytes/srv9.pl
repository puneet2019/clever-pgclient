#!/usr/bin/perl
# srv9.pl PORT: a scripted server that prints every message it is sent, whole (type, length, the body with every non-printable byte escaped; the random
# part of a statement's name is replaced by X), and answers like a quiet server: every statement is NoData, an Execute is answered with the tag of its
# statement (COMMIT, BEGIN, ROLLBACK, else SELECT 0) and ReadyForQuery carries the transaction state. tests/bytes.sh compares two builds of the client by it.
use strict; use warnings; use IO::Socket::INET;
$| = 1; $SIG{PIPE} = 'IGNORE'; $SIG{CHLD} = 'IGNORE';
my ($port) = @ARGV;
my $L = IO::Socket::INET->new(LocalAddr=>'127.0.0.1', LocalPort=>$port, Listen=>8, ReuseAddr=>1) or die "listen $!";
sub m1 { my ($t, $b) = @_; $t . pack('N', length($b) + 4) . $b }
sub par { m1('S', "$_[0]\0$_[1]\0") }
my $LOGIN = m1('R', pack('N', 0)) . par('client_encoding', 'UTF8') . m1('K', pack('NN', 1, 2)) . m1('Z', 'I');
sub rdn { my ($s, $n) = @_; my $b = ''; while (length($b) < $n) { my $r = sysread($s, $b, $n - length($b), length $b); return undef unless $r } $b }
sub esc { my $x = shift; $x =~ s/([^\x20-\x7e])/sprintf('\\x%02x', ord($1))/ge; $x =~ s/c[0-9a-f]{16}_/cX_/g; $x }
while (1) {
  my $s = $L->accept or next;
  if (fork) { close $s; next }
  close $L; setsockopt($s, 6, 1, 1);
  my $h = rdn($s, 4) // exit; my $b = rdn($s, unpack('N', $h) - 4) // exit;
  syswrite($s, $LOGIN);
  my (%sql, $last, $st, $out) = (); $st = 'I'; $out = ''; $last = '';
  while (1) {
    my $hd = rdn($s, 5) // exit; my ($t, $l) = unpack('aN', $hd);
    my $body = $l > 4 ? rdn($s, $l - 4) // exit : ''; print $t, ' ', $l, ' ', esc($body), "\n"; exit if $t eq 'X';
    if ($t eq 'P') { my ($name, $q) = split /\0/, $body, 3; $sql{$name} = $q; $last = $q; $out .= m1('1', '') }
    elsif ($t eq 'B') { $out .= m1('2', '') }
    elsif ($t eq 'D') { $out .= ($body =~ /^S/ ? m1('t', pack('n', 0)) : '') . m1('n', '') }
    elsif ($t eq 'E') {
      my $q = $last // ''; my $tag = 'SELECT 0';
      if ($q =~ /^\s*BEGIN/i) { $tag = 'BEGIN'; $st = 'T' } elsif ($q =~ /^\s*COMMIT/i) { $tag = 'COMMIT'; $st = 'I' } elsif ($q =~ /^\s*ROLLBACK/i) { $tag = 'ROLLBACK'; $st = 'I' }
      $out .= m1('C', "$tag\0")
    }
    elsif ($t eq 'C') { $out .= m1('3', '') }
    elsif ($t eq 'S') { $out .= m1('Z', $st); syswrite($s, $out); $out = '' }
  }
}
