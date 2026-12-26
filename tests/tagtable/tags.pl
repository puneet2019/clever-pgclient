#!/usr/bin/perl
# tags.pl PORT: what PostgreSQL really answers to COMMIT, ROLLBACK, ABORT and PREPARE TRANSACTION, inside and outside an explicit transaction block, in the simple protocol (one Query of two statements) and the
# extended protocol (a batch: both statements, one Sync; a pipeline: a Sync behind each). For each: the command tags, the notices, the error, the status of the last ReadyForQuery, and whether the row of the INSERT in front
# of it was kept (looked at by a second connection after the first has ended). The table that the rule of mayHaveRun for a script and a batch follows (README, "the tag of a statement").
use strict; use warnings; use IO::Socket::INET;
my $port = shift;
sub conn { my $s = IO::Socket::INET->new(PeerAddr => '127.0.0.1', PeerPort => $port) or die; my $b = pack('N', 196608) . "user\0postgres\0database\0postgres\0\0"; syswrite($s, pack('N', length($b) + 4) . $b); rd($s, 'Z'); $s }
sub msg { my ($s) = @_; my $h = ''; sysread($s, $h, 5) == 5 or return; my ($t, $l) = unpack('aN', $h); my $b = ''; while (length($b) < $l - 4) { sysread($s, my $x, $l - 4 - length($b)) or last; $b .= $x } ($t, $b) }
sub rd { my ($s, $stop) = @_; my @r; while (my ($t, $b) = msg($s)) { push @r, [$t, $b]; last if $t eq $stop } @r }
sub m1 { my ($t, $b) = @_; $t . pack('N', length($b) + 4) . $b }
sub parse { m1('P', "\0$_[0]\0" . pack('n', 0)) . m1('B', "\0\0" . pack('nnn', 0, 0, 0)) . m1('E', "\0" . pack('N', 0)) }
sub summary { my @r = @_; my (@tags, @notes, $err, $st); for (@r) { my ($t, $b) = @$_; if ($t eq 'C') { $b =~ s/\0$//; push @tags, $b } elsif ($t eq 'N') { $b =~ /M([^\0]*)/; push @notes, $1 } elsif ($t eq 'E') { $b =~ /M([^\0]*)/; $err = $1 } elsif ($t eq 'Z') { $st = $b } } sprintf('tags [%s] notices [%s] error [%s] status %s', join('; ', @tags), join('; ', @notes), $err // '-', $st // '?') }
my $c = conn(); syswrite($c, m1('Q', "CREATE TABLE IF NOT EXISTS tt (a int8)\0")); rd($c, 'Z'); syswrite($c, m1('Q', "ROLLBACK PREPARED 'tx1'\0")); rd($c, 'Z');
printf("%-8s %-9s %-20s %s\n", 'protocol', 'block', 'statement', 'result (the first statement is INSERT INTO tt VALUES (1))');
for my $proto ('simple', 'batch', 'pipeline') {
  for my $block ('outside', 'inside') {
    for my $x ('COMMIT', 'ROLLBACK', 'ABORT', "PREPARE TRANSACTION 'tx1'") {
      my $s = conn(); syswrite($s, m1('Q', "TRUNCATE tt\0")); rd($s, 'Z');
      if ($block eq 'inside') { syswrite($s, m1('Q', "BEGIN\0")); rd($s, 'Z') }
      my @r;
      if ($proto eq 'simple') { syswrite($s, m1('Q', "INSERT INTO tt VALUES (1); $x\0")); @r = rd($s, 'Z') }
      elsif ($proto eq 'batch') { syswrite($s, parse("INSERT INTO tt VALUES (1)") . parse($x) . m1('S', '')); @r = rd($s, 'Z') }
      else { syswrite($s, parse("INSERT INTO tt VALUES (1)") . m1('S', '') . parse($x) . m1('S', '')); @r = rd($s, 'Z'); push @r, rd($s, 'Z') }
      my $sum = summary(@r);
      close $s; sleep 0.2;
      my $k = conn(); syswrite($k, m1('Q', "SELECT count(*) FROM tt\0")); my @q = rd($k, 'Z'); my ($n) = map { unpack('x6a*', $_->[1]) } grep { $_->[0] eq 'D' } @q;
      syswrite($k, m1('Q', "SELECT count(*) FROM pg_prepared_xacts\0")); my @p = rd($k, 'Z'); my ($px) = map { unpack('x6a*', $_->[1]) } grep { $_->[0] eq 'D' } @p;
      syswrite($k, m1('Q', "ROLLBACK PREPARED 'tx1'\0")); rd($k, 'Z'); close $k;
      printf("%-8s %-9s %-26s %s; row kept: %s%s\n", $proto, $block, $x, $sum, ($n // '?') ? 'yes' : 'no', ($px // 0) ? ' (a prepared transaction holds it)' : '');
    }
  }
}
