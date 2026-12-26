#!/usr/bin/perl
# srv3.pl PORT MODE: a scripted PostgreSQL server that says what it was sent.
# After the login it reads the client's flights (messages up to a Sync), prints one line for each:
#   `flight t=MS: P(sql) B E P(sql) B D E S`, MS the time since the login ended, and answers each
# message as a server does: ParseComplete, BindComplete, ParameterDescription and NoData, a CommandComplete
# (BEGIN, COMMIT, ROLLBACK, or SELECT 0 for anything else), and a ReadyForQuery with the state that the
# BEGIN, COMMIT and ROLLBACK it was sent make: I, T, or E after an error inside a transaction. Modes:
#   plain           as above
#   parsefail       a statement whose text is FAIL is refused at Parse (42601)
#   rollback-fails  ROLLBACK is answered by an error (XX000) and the transaction stays failed
#   commit-rollback COMMIT is answered by the tag ROLLBACK (a failed transaction)
#   commit-cut      the connection is closed when the COMMIT arrives; commit-silent: no answer to it
use strict; use warnings; use IO::Socket::INET; use Time::HiRes qw(time);
$| = 1; $SIG{PIPE} = 'IGNORE'; $SIG{CHLD} = 'IGNORE';
my ($port, $mode) = @ARGV;
my $L = IO::Socket::INET->new(LocalAddr=>'127.0.0.1', LocalPort=>$port, Listen=>8, ReuseAddr=>1) or die "listen $!";
sub m1 { my ($t, $b) = @_; $t . pack('N', length($b) + 4) . $b }
sub par { m1('S', "$_[0]\0$_[1]\0") }
sub rfq { m1('Z', $_[0]) }
sub err { m1('E', "SERROR\0VERROR\0C$_[0]\0M$_[1]\0\0") }
my $LOGIN = m1('R', pack('N', 0)) . par('client_encoding', 'UTF8') . m1('K', pack('NN', 1, 2)) . rfq('I');
sub rdn { my ($s, $n) = @_; my $b = ''; while (length($b) < $n) { my $r = sysread($s, $b, $n - length($b), length $b); return undef unless $r } $b }
ACCEPT: while (1) {
  my $s = $L->accept or next;
  if (fork) { close $s; next }
  close $L;
  setsockopt($s, 6, 1, 1);
  my $h = rdn($s, 4) // exit; my $b = rdn($s, unpack('N', $h) - 4) // exit;
  syswrite($s, $LOGIN);
  my $t0 = time; my $state = 'I'; my $sql = '';
  FLIGHT: while (1) {
    my (@trace, $out, $skip); $out = '';
    while (1) {
      my $hd = rdn($s, 5); last FLIGHT unless defined $hd;
      my ($t, $l) = unpack('aN', $hd);
      my $body = $l > 4 ? rdn($s, $l - 4) : ''; last FLIGHT unless defined $body;
      last FLIGHT if $t eq 'X';
      if ($t eq 'P') { my (undef, $q) = split /\0/, $body, 3; $sql = $q; push @trace, "P($q)" } else { push @trace, $t }
      if ($t eq 'S') {
        $out .= rfq($state);
        printf "flight t=%d: %s\n", ($t0 ? 1000 * (time - $t0) : 0), join(' ', @trace);
        syswrite($s, $out);
        last;
      }
      next if $skip;
      if ($t eq 'P') {
        if ($mode eq 'parsefail' && $sql eq 'FAIL') { $out .= err('42601', 'syntax error'); $skip = 1; $state = 'E' if $state eq 'T'; next }
        $out .= m1('1', '');
      } elsif ($t eq 'B') { $out .= m1('2', '')
      } elsif ($t eq 'D') { $out .= m1('t', pack('n', 0)) . m1('n', '')
      } elsif ($t eq 'E') {
        if ($state eq 'E' && $sql !~ /^(ROLLBACK|COMMIT)/) { $out .= err('25P02', 'current transaction is aborted'); $skip = 1; next }
        if ($sql eq 'COMMIT' && $mode eq 'commit-cut') { close $s; exit }
        if ($sql eq 'COMMIT' && $mode eq 'commit-silent') { sleep 6; close $s; exit }
        if ($sql eq 'BEGIN') { $state = 'T'; $out .= m1('C', "BEGIN\0") }
        elsif ($sql eq 'COMMIT') {
          if ($mode eq 'commit-rollback' || $state eq 'E') { $state = 'I'; $out .= m1('C', "ROLLBACK\0") }
          else { $state = 'I'; $out .= m1('C', "COMMIT\0") }
        }
        elsif ($sql eq 'ROLLBACK') {
          if ($mode eq 'rollback-fails') { $out .= err('XX000', 'cannot roll back'); $skip = 1; next }
          $state = 'I'; $out .= m1('C', "ROLLBACK\0")
        }
        elsif ($sql eq 'FAIL2') { $out .= err('23505', 'duplicate'); $skip = 1; $state = 'E' if $state eq 'T'; next }
        else { $out .= m1('C', "SELECT 0\0") }
      }
    }
  }
  close $s;
  exit;
}
