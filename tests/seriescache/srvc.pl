#!/usr/bin/perl
# srvc.pl PORT: a scripted server for the statement cache inside a series (tests/seriescache). It prints every message it is sent in a short form (P name sql, B portal statement,
# D, E, C, S, Q text; the names of statements are numbered N1, N2 .. by their first Parse) and answers like a quiet server that knows its prepared statements: a Bind of a name
# it does not know is the error 26000, with everything ignored up to the next Sync; DISCARD ALL and DEALLOCATE ALL empty the set (and answer with their tags), a statement
# `/*forget*/` empties it without a word (the server forgot what the client still holds); a parameter $n is described as text (25); a Query message is answered with SELECT 0.
use strict; use warnings; use IO::Socket::INET;
$| = 1; $SIG{PIPE} = 'IGNORE'; $SIG{CHLD} = 'IGNORE';
my ($port) = @ARGV;
my $L = IO::Socket::INET->new(LocalAddr=>'127.0.0.1', LocalPort=>$port, Listen=>8, ReuseAddr=>1) or die "listen $!";
sub m1 { my ($t, $b) = @_; $t . pack('N', length($b) + 4) . $b }
my $LOGIN = m1('R', pack('N', 0)) . m1('S', "client_encoding\0UTF8\0") . m1('K', pack('NN', 1, 2)) . m1('Z', 'I');
sub rdn { my ($s, $n) = @_; my $b = ''; while (length($b) < $n) { my $r = sysread($s, $b, $n - length($b), length $b); return undef unless $r } $b }
while (1) {
  my $s = $L->accept or next;
  if (fork) { close $s; next }
  close $L; setsockopt($s, 6, 1, 1);
  my $h = rdn($s, 4) // exit; my $b = rdn($s, unpack('N', $h) - 4) // exit;
  syswrite($s, $LOGIN);
  my (%prep, %num, $cur, $out, $skip, $nn) = (); $out = ''; $cur = ''; $skip = 0; $nn = 0;
  my $nm = sub { my $n = shift; return '""' if $n eq ''; $num{$n} //= 'N' . ++$nn; $num{$n} };
  while (1) {
    my $hd = rdn($s, 5) // exit; my ($t, $l) = unpack('aN', $hd);
    my $body = $l > 4 ? rdn($s, $l - 4) // exit : ''; exit if $t eq 'X';
    if ($t eq 'P') { my ($name, $q) = split /\0/, $body, 3; print "P ", $nm->($name), " $q", $skip ? " (ignored)" : "", "\n"; next if $skip; $prep{$name} = $q if $name ne ''; $cur = $q; $out .= m1('1', '') }
    elsif ($t eq 'B') { my ($portal, $st) = split /\0/, $body, 3; print "B ", $nm->($st // ''), $skip ? " (ignored)" : "", "\n"; next if $skip;
      if (($st // '') ne '' && !exists $prep{$st}) { $out .= m1('E', "SERROR\0C26000\0Mprepared statement does not exist\0\0"); $skip = 1 } else { $cur = $prep{$st} if ($st // '') ne ''; $out .= m1('2', '') } }
    elsif ($t eq 'D') { print "D", $skip ? " (ignored)" : "", "\n"; next if $skip; my %u; $u{$_} = 1 for ($cur =~ /\$(\d+)/g); my $c = scalar keys %u;
      $out .= (substr($body, 0, 1) eq 'S' ? m1('t', pack('n', $c) . (pack('N', 25) x $c)) : '') . m1('n', '') }
    elsif ($t eq 'E') { print "E", $skip ? " (ignored)" : "", "\n"; next if $skip; my $tag = 'SELECT 0';
      if ($cur =~ /^\s*BEGIN/i) { $tag = 'BEGIN' } elsif ($cur =~ /^\s*DISCARD ALL/i) { %prep = (); $tag = 'DISCARD ALL' } elsif ($cur =~ /^\s*DEALLOCATE ALL/i) { %prep = (); $tag = 'DEALLOCATE ALL' } elsif ($cur =~ m{/\*forget\*/}) { %prep = () }
      $out .= m1('C', "$tag\0") }
    elsif ($t eq 'C') { my $n = substr($body, 1); $n =~ s/\0.*//s; print "C ", $nm->($n), "\n"; next if $skip; delete $prep{$n}; $out .= m1('3', '') }
    elsif ($t eq 'H') { print "H\n"; syswrite($s, $out) if length $out; $out = '' }
    elsif ($t eq 'S') { print "S\n"; $skip = 0; $out .= m1('Z', 'I'); syswrite($s, $out); $out = '' }
    elsif ($t eq 'Q') { my $q = $body; $q =~ s/\0$//; print "Q $q\n"; syswrite($s, m1('C', "SELECT 0\0") . m1('Z', 'I')) }
    else { print "? $t\n" }
  }
}
