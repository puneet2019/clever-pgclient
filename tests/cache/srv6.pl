#!/usr/bin/perl
# srv6.pl PORT MODE: a scripted PostgreSQL server for the statement cache. It prints one line for each flight
# it was sent (the messages up to a Sync, with the names of statements as the client chose them, `cN` for the Nth name):
#   P[name](sql)  B[portal>name]  DS[name] or DP[name]  E  CS[name]  S
# and answers each message as a server does: ParseComplete, BindComplete, ParameterDescription and NoData for a statement, NoData for a
# portal, CommandComplete `SELECT 0`, CloseComplete, ReadyForQuery. The mode says what goes wrong:
#   plain        nothing
#   stale        the first Bind of a named statement after its third use is answered 0A000 once; stale26: 26000; stale25: 25P02 (a failed transaction)
#   other        like stale, but the error is 22012 (not one that is repeated)
#   firstbind    the first Bind of a named statement is answered 22012 (the entry has no parameter types then)
#   slowrep      like stale, but the flight after the 0A000 (the repeat) is answered after 1.5 s
#   newbind      the Bind of a flight that Parsed a named statement is answered 0A000 once (a new entry)
#   full         every Bind of a named statement whose text holds FULL is answered 0A000 (a planner that always refuses)
#   pgb          like PgBouncer: after a statement `DDL`, a named statement whose exact text was parsed before is answered 0A000 at every Bind
#   stale-always every Bind of a named statement is answered 0A000
#   exec0A000    every Execute of a named statement is answered 0A000 (the statement itself raised it)
#   parse-bad    a Parse of the text BAD is answered 42601
#   extreme      Describe answers six columns (timestamp, timestamptz, date, two numerics, timestamp) and Execute one row of extreme binary values
#   silent       the login is answered, then nothing is ever sent (a server that has stopped answering)
#   pool-sess0   session mode with max_prepared_statements 0: the cache stays on (only transaction mode with 0 turns it off)
#   pool-tx0, pool-session, pool-cap2   the login says pgbouncer.pool_mode transaction / session and max_prepared_statements 0 / 100 / 2
use strict; use warnings; use IO::Socket::INET; use Time::HiRes qw(time);
$| = 1; $SIG{PIPE} = 'IGNORE'; $SIG{CHLD} = 'IGNORE';
my ($port, $mode) = @ARGV;
my $L = IO::Socket::INET->new(LocalAddr=>'127.0.0.1', LocalPort=>$port, Listen=>8, ReuseAddr=>1) or die "listen $!";
sub m1 { my ($t, $b) = @_; $t . pack('N', length($b) + 4) . $b }
sub par { m1('S', "$_[0]\0$_[1]\0") }
sub err { m1('E', "SERROR\0VERROR\0C$_[0]\0M$_[1]\0\0") }
my $extra = '';
$extra = par('pgbouncer.pool_mode', 'transaction') . par('pgbouncer.max_prepared_statements', '0') if $mode eq 'pool-tx0';
$extra = par('pgbouncer.pool_mode', 'session') . par('pgbouncer.max_prepared_statements', '100') if $mode eq 'pool-session';
$extra = par('pgbouncer.pool_mode', 'transaction') . par('pgbouncer.max_prepared_statements', '2') if $mode eq 'pool-cap2';
$extra = par('pgbouncer.pool_mode', 'session') . par('pgbouncer.max_prepared_statements', '0') if $mode eq 'pool-sess0';
sub fld { my ($n, $oid) = @_; "$n\0" . pack('NnNnNn', 0, 0, $oid, 8, 0xFFFFFFFF, 1) }
my $RD = m1('T', pack('n', 11) . fld('a', 1114) . fld('b', 1184) . fld('c', 1082) . fld('d', 1700) . fld('e', 1700) . fld('f', 1114) . fld('g', 1700) . fld('h', 1700) . fld('i', 1700) . fld('j', 1700) . fld('k', 1700));
sub col { pack('N', length($_[0])) . $_[0] }
my $ROW = m1('D', pack('n', 11) . col(pack('H*', '8000000000000001')) . col(pack('H*', '8000000000000002')) . col(pack('H*', '80000001'))
  . col(pack('nnnn', 1, 0x7FFF, 0, 0) . pack('n', 1)) . col(pack('nnnn', 1, 0x8000, 0, 0x3FFF) . pack('n', 1)) . col(pack('H*', '7FFFFFFFFFFFFFFE'))
  . col(pack('nnnn', 3, 1, 0, 3) . pack('nnn', 1, 2345, 6780)) . col(pack('nnnn', 1, 0xFFFF, 0x4000, 4) . pack('n', 1))
  . col(pack('nnnn', 1, 0, 0, 16384) . pack('n', 1)) . col(pack('nnnn', 1, 0, 0, 0) . pack('n', 10000)) . col(pack('nnnn', 1, 0, 0, 0) . pack('nn', 1, 7)));
my $LOGIN = m1('R', pack('N', 0)) . par('client_encoding', 'UTF8') . $extra . m1('K', pack('NN', 1, 2)) . m1('Z', 'I');
sub rdn { my ($s, $n) = @_; my $b = ''; while (length($b) < $n) { my $r = sysread($s, $b, $n - length($b), length $b); return undef unless $r } $b }
while (1) {
  my $s = $L->accept or next;
  if (fork) { close $s; next }
  close $L; setsockopt($s, 6, 1, 1);
  my $h = rdn($s, 4) // exit; my $b = rdn($s, unpack('N', $h) - 4) // exit;
  syswrite($s, $LOGIN);
  my (%names, %binds, %np, %sqlOf, %seen, %old); my $ddl = 0; my $n = 0; my $staleDone = 0; my $fbDone = 0;
  sub nm { my ($x, $names, $nref) = @_; return '' if $x eq ''; $names->{$x} //= 'c' . ++$$nref; $names->{$x} }
  while (1) {
    my (@trace, $out, $skip, $slow); $out = '';
    while (1) {
      my $hd = rdn($s, 5) // exit; my ($t, $l) = unpack('aN', $hd);
      my $body = $l > 4 ? rdn($s, $l - 4) // exit : ''; exit if $t eq 'X';
      my $named = 0;
      if ($t eq 'P') { my ($name, $sql, $rest) = split /\0/, $body, 3; $named = $name ne ''; $np{$name} = unpack('n', $rest // "\0\0"); $slow = 1 if $staleDone && $named && $mode eq 'slowrep'; (my $shown = $sql) =~ s/\n/\\n/g; $shown =~ s/-- r[0-9a-f]{16}_/-- rP_/; push @trace, 'P[' . nm($name, \%names, \$n) . "]($shown)";
        $binds{last} = $sql; $binds{pnamed} = 1 if $named; if ($named) { $sqlOf{$name} = $sql; $seen{$sql} = 1 } if ($sql eq 'DDL') { $ddl = 1; %old = %seen }
        unless ($skip) { if ($mode eq 'parse-bad' && $sql eq 'BAD') { $out .= err('42601', 'syntax error'); $skip = 1 } else { $out .= m1('1', '') } } }
      elsif ($t eq 'B') { my ($portal, $name) = split /\0/, $body, 3; $name //= ''; push @trace, 'B[' . $portal . '>' . nm($name, \%names, \$n) . ']';
        $binds{named} = $name ne '';
        $binds{uses}{$name}++ if $name ne '';
        unless ($skip) {
          if ($name ne '' && $mode eq 'firstbind' && !$fbDone) { $fbDone = 1; $out .= err('22012', 'division by zero'); $skip = 1 }
          elsif ($name ne '' && $mode eq 'full' && ($sqlOf{$name} // '') =~ /FULL/) { $out .= err('0A000', 'FULL JOIN is only supported with merge-joinable or hash-joinable join conditions'); $skip = 1 }
          elsif ($name ne '' && $mode eq 'pgb' && $ddl && $old{$sqlOf{$name} // ''}) { $out .= err('0A000', 'cached plan must not change result type'); $skip = 1 }
          elsif ($name ne '' && $mode eq 'newbind' && !$staleDone && $binds{pnamed}) { $staleDone = 1; $out .= err('0A000', 'cached plan must not change result type'); $skip = 1 }
          elsif ($name ne '' && ($mode eq 'stale-always' || (($mode eq 'stale' || $mode eq 'stale26' || $mode eq 'stale25' || $mode eq 'other' || $mode eq 'slowrep') && !$staleDone && $binds{uses}{$name} >= 2))) {
            $staleDone = 1; $out .= err($mode eq 'stale26' ? '26000' : $mode eq 'stale25' ? '25P02' : $mode eq 'other' ? '22012' : '0A000', 'cached plan must not change result type'); $skip = 1 }
          else { $out .= m1('2', '') } } }
      elsif ($t eq 'D') { my $k = substr($body, 0, 1); my $name = substr($body, 1); $name =~ s/\0$//; push @trace, 'D' . $k . '[' . nm($name, \%names, \$n) . ']';
        unless ($skip) { if ($mode eq 'full' && $k eq 'S' && ($sqlOf{$name} // '') =~ /FULL/) { $out .= err('0A000', 'FULL JOIN is only supported with merge-joinable or hash-joinable join conditions'); $skip = 1; next } my $c = $np{$name} // 0; $out .= ($k eq 'S' ? m1('t', pack('n', $c) . pack('N', 23) x $c) : '') . ($mode eq 'extreme' ? $RD : m1('n', '')) } }
      elsif ($t eq 'E') { push @trace, 'E';
        unless ($skip) { if ($mode eq 'exec0A000' && $binds{named}) { $out .= err('0A000', 'feature not supported'); $skip = 1 } else { $out .= ($mode eq 'extreme' ? $ROW : '') . m1('C', "SELECT 0\0") } } }
      elsif ($t eq 'C') { my $k = substr($body, 0, 1); my $name = substr($body, 1); $name =~ s/\0$//; push @trace, 'C' . $k . '[' . nm($name, \%names, \$n) . ']';
        $out .= m1('3', '') unless $skip }
      elsif ($t eq 'S' && $mode eq 'silent') { next }
      elsif ($t eq 'S') { push @trace, 'S'; $binds{pnamed} = 0; $out .= m1('Z', 'I'); select(undef, undef, undef, 1.5) if $slow; print join(' ', @trace), "\n"; syswrite($s, $out); last }
    }
  }
}
