#!/usr/bin/perl
# srv.pl PORT MODE LOG: a scripted server for tests/cancel (one process, every connection through select). A client logs in (AuthenticationOk, BackendKeyData pid 77 key 0x89ABCDEF, ReadyForQuery); then every Sync that
# arrives is answered at once (ParseComplete, BindComplete, NoData, CommandComplete, ReadyForQuery), except the first one of a MODE that holds it. A connection whose first message is a CancelRequest is a cancel: the MODE says what it does.
# Modes: late23 (as late57, but the first held statement fails with its own error 23505 and the others finish without an error), lateA, lateB (as repeat, but the fourth query is answered 0.1 s late with 0A000 or 26000: a client that is stopped over its limit finds the answer at its last look), srv57 (the fourth query is answered at once with 57014: the server's own, nobody cancelled), poolT, poolS (the login announces pgbouncer.pool_mode transaction or statement; every flight is answered at once), not57 (the held flight is answered by the cancel with three NotificationResponse and then 57014), not57b (two NotificationResponse at once, then as not57), bind57 and bind57s (as repeat, but the held hit is answered with 57014 at its Bind when the cancel comes), late57 (a pipeline: the first statement is answered, the others wait for the cancel; the last of them is then answered with 57014 and every one before it without an error: the cancel hit a later statement than the first unanswered one), lateok (the same, no 57014 at all), finish2 (as finish, but the SECOND flight is held: a pipeline's second statement), nolisten (selfend, and the listening socket is closed after the login: a cancel finds no connection), diemid (the held query is not answered: the session is ended 200 ms after it came), z57, eof57, fatal57 (the held flight, cancelled: an ErrorResponse 57014 and then silence, the end of the connection, a FATAL 57P01), untyped (the ParameterDescription says that the float parameter is text, the flight is held, a cancel is answered with 57014 and ReadyForQuery), deaf (after the login the server reads nothing from the client), bigrow (a row of 2 MB is sent, the flight held; a cancel is answered with another row of 2 MB, 57014 and ReadyForQuery), selfend (the first query is answered by the server itself after 400 ms; cancels end at once and do nothing), slowend (the same, and a cancel connection is closed 300 ms after it came), hangend (the same, and a cancel connection is never closed), swallow1 (the first cancel is swallowed, the second makes the held flight finish), bigcancel (the first cancel is answered with 2,000 rows, an ErrorResponse 57014 and the ReadyForQuery in one send: exactly one cancel must arrive), closelisten (the first cancel is taken, then the listening socket is closed and the flight ends with a 57014 200 ms later), endless (a result that never ends: after the query the server sends rows without a pause and never a ReadyForQuery; a cancel does nothing), late (the answer, 40 rows of int8 and the end, comes 160 ms after the query, whatever happens meanwhile; a cancel does nothing), repeat (the first flight is answered, the second, a hit of the same text, is held and the cancel makes the server say 26000: the statement must not be sent again), blackhole (after the login nothing more is accepted: a cancel
# connection never gets through), finish (the cancel makes the held flight end by itself: tag and ReadyForQuery), ownerr (an ErrorResponse 23505 then ReadyForQuery), fatal (FATAL 57P01, the session ends), ignore (nothing happens, the cancel
# connection ends cleanly: also what a cancel does that reaches another server), hang (the cancel connection is never closed), resetfinish (as finish, and the cancel connection is reset; resetfinishT: the ReadyForQuery says T, a transaction block is open), burst (no hold: the flight
# is answered at once after 50,000 notices), unasked (no hold: an ErrorResponse 57014 and ReadyForQuery with nobody having cancelled), plain (no hold, nothing special).
# LOG gets one line per event: "query N", "cancel", "cancel key ok", "answered N", "end".
use strict; use warnings; use Socket; use IO::Socket::INET; use IO::Select; $| = 1; $SIG{PIPE} = 'IGNORE';
my ($port, $mode, $log) = @ARGV;
open(my $LG, '>>', $log) or die; select((select($LG), $| = 1)[0]);
sub lg { print $LG "@_\n" }
my $L = IO::Socket::INET->new(Listen => ($mode eq 'blackhole' ? 1 : 16), LocalAddr => '127.0.0.1', LocalPort => $port, ReuseAddr => 1) or die "bind $!";
my $sel = IO::Select->new($L);
use Time::HiRes qw(time);
my (%due, %stream, %cancelOpen, %closeAt);
my $cancelN = 0;
my $dieAt = 0;
my $chunk = m1('D', pack('nNq>', 1, 8, 7)) x 40000;
my (%buf, %kind, $main, $queries, $held, $heldErr, %done, @dummies, @laters);
$queries = 0; $held = 0;
sub m1 { my ($t, $b) = @_; $t . pack('N', length($b) + 4) . $b }
sub notif { my ($ch, $pl) = @_; m1('A', pack('N', 4242) . $ch . "\0" . $pl . "\0") }
sub ready { m1('Z', $mode =~ /T$/ ? 'T' : 'I') }
my %d;
sub answer { my ($sock, $msgs, $dk) = @_; my $o = ''; for my $t (@$msgs) { if ($t eq 'P') { $o .= m1('1', '') } elsif ($t eq 'B') { $o .= m1('2', '') } elsif ($t eq 'D') { $o .= ($dk->[0] && $dk->[0] eq 'S' ? m1('t', $mode =~ /^(repeat|bind57|bind57s)$/ ? pack('nN', 1, 23) : pack('n', 0)) : '') . m1('n', ''); shift @$dk } elsif ($t eq 'E') { $o .= m1('C', "SELECT 0\0") } elsif ($t eq 'C') { $o .= m1('3', '') } elsif ($t eq 'Q') { $o .= m1('C', "SELECT 0\0") } } $o }
sub send_all { my ($s, $d) = @_; while (length $d) { my $n = syswrite($s, $d); last unless defined $n; $d = substr($d, $n) } }
sub drop { my $s = shift; delete $stream{$s}; delete $cancelOpen{$s}; delete $closeAt{$s}; $sel->remove($s); delete $buf{$s}; delete $kind{$s}; if (defined $main && $main == $s) { undef $main } close $s }
while (1) {
  for my $k (keys %due) { if (time >= $due{$k}[0]) { send_all($due{$k}[3], $due{$k}[1]); lg('answered ' . $due{$k}[2]); delete $due{$k} } }
  for my $k (keys %closeAt) { if (exists $closeAt{$k} && time >= $closeAt{$k}[0]) { my $c = $closeAt{$k}[1]; drop($c) } }
  if ($dieAt && time >= $dieAt) { $dieAt = 0; drop($main) if defined $main }
  for my $k (keys %stream) { send_all($stream{$k}, $chunk) }
  for my $s ($sel->can_read(%stream ? 0 : ($mode =~ /^(late|endless|slowend|slowend15|selfend|hangend|nolisten|diemid)$/ ? 0.01 : 0.2))) {
    if ($s == $L) { my $c = $L->accept or next; $sel->add($c); $buf{$c} = ''; $kind{$c} = 'new'; next }
    if ($mode eq 'deaf' && defined $kind{$s} && $kind{$s} eq 'main') { select(undef, undef, undef, 0.01); next }
    my $n = sysread($s, my $d, 65536);
    if (!$n) {
      lg('end') if defined $main && $main == $s;
      # slowend: a cancel connection counts as open until its own time, whatever the client did with its end
      if (defined $kind{$s} && $kind{$s} eq 'cancel' && exists $closeAt{$s}) { $sel->remove($s); next }
      drop($s); next
    }
    $buf{$s} .= $d;
    if ($kind{$s} eq 'new') {
      next if length($buf{$s}) < 8;
      my ($len, $code) = unpack('NN', $buf{$s});
      next if length($buf{$s}) < $len;
      if ($code == 99999999) { lg('ping'); drop($s); next }
      if ($code == 80877102) {
        my ($pid, $key) = unpack('NN', substr($buf{$s}, 8, 8));
        lg('cancel'); lg('cancel key ok') if $key == 0x89ABCDEF && $pid == 77;
        $kind{$s} = 'cancel'; $cancelOpen{$s} = 1;
        if ($mode eq 'hang' || $mode eq 'hangend' || $mode eq 'hangall') { next }
        if ($mode eq 'slowend') { $closeAt{$s} = [time + ($ENV{SRV_SLOWEND_MS} // 300) / 1000, $s]; next }
        if ($mode eq 'slowend15') { $closeAt{$s} = [time + 1.5, $s]; next }
        if ($mode eq 'swallow1') { $cancelN++; if ($cancelN == 1) { drop($s); next } }
        if ($mode =~ /^resetfinish/) { setsockopt($s, SOL_SOCKET, SO_LINGER, pack('ii', 1, 0)) }
        if (defined $main && $held && $key == 0x89ABCDEF && $mode ne 'ignore') {
          if ($mode eq 'finish' || $mode eq 'finish2' || $mode eq 'swallow1' || $mode =~ /^resetfinish/) { send_all($main, $held . ready()) }
          elsif ($mode eq 'not57' || $mode eq 'not57b') {
            send_all($main, $heldErr . ($mode eq 'not57' ? notif('c1', 'p1') . notif('c1', 'p2') . notif('c2', '') : '') . m1('E', "SERROR\0VERROR\0C57014\0Mcanceling statement due to user request\0\0") . ready());
          }
          elsif ($mode eq 'late23') {
            my $o = '';
            for my $i (0 .. $#laters) { my ($x, $xe) = @{$laters[$i]}; $o .= ($i == 0) ? $xe . m1('E', "SERROR\0VERROR\0C23505\0Mduplicate key value violates unique constraint\0\0") . ready() : $x . ready() }
            @laters = (); send_all($main, $o);
          }
          elsif ($mode eq 'two57') {
            my $o = '';
            for my $i (0 .. $#laters) { my ($x, $xe) = @{$laters[$i]}; $o .= ($i == 0 || $i == $#laters) ? $xe . m1('E', "SERROR\0VERROR\0C57014\0Mcanceling statement due to user request\0\0") . ready() : $x . ready() }
            @laters = (); send_all($main, $o);
          }
          elsif ($mode eq 'late57' || $mode eq 'lateok') {
            my $o = '';
            for my $i (0 .. $#laters) { my ($x, $xe) = @{$laters[$i]}; $o .= ($i == $#laters && $mode eq 'late57') ? $xe . m1('E', "SERROR\0VERROR\0C57014\0Mcanceling statement due to user request\0\0") . ready() : $x . ready() }
            @laters = (); send_all($main, $o);
          }
          elsif ($mode eq 'ownerr') { send_all($main, $heldErr . m1('E', "SERROR\0VERROR\0C23505\0Mduplicate key value violates unique constraint\0\0") . ready()) }
          elsif ($mode =~ /^bind57/) { send_all($main, m1('E', "SERROR\0VERROR\0C57014\0Mcanceling statement due to user request\0\0") . ready()) }
          elsif ($mode eq 'repeat') { send_all($main, $heldErr . m1('E', "SERROR\0VERROR\0C26000\0Mprepared statement does not exist\0\0") . ready()) }
          elsif ($mode eq 'z57' || $mode eq 'eof57' || $mode eq 'fatal57') {
            send_all($main, $heldErr . m1('E', "SERROR\0VERROR\0C57014\0Mcanceling statement due to user request\0\0"));
            if ($mode eq 'fatal57') { send_all($main, m1('E', "SFATAL\0VFATAL\0C57P01\0Mterminating connection due to administrator command\0\0")) }
            drop($main) if $mode ne 'z57';
          }
          elsif ($mode eq 'untyped') { send_all($main, m1('E', "SERROR\0VERROR\0C57014\0Mcanceling statement due to user request\0\0") . ready()) }
          elsif ($mode eq 'bigrow') {
            send_all($main, m1('D', pack('nN', 1, 2000000) . ('x' x 2000000)) . m1('E', "SERROR\0VERROR\0C57014\0Mcanceling statement due to user request\0\0") . ready());
          }
          elsif ($mode eq 'bigcancel') {
            my $T = m1('T', pack('n', 1) . "g\0" . pack('NnNnNn', 0, 0, 20, 8, 0xFFFFFFFF, 1));
            my $e = m1('E', "SERROR\0VERROR\0C57014\0Mcanceling statement due to user request\0\0");
            send_all($main, m1('1', '') . m1('2', '') . m1('t', pack('n', 0)) . $T . join('', map { m1('D', pack('nNq>', 1, 8, $_)) } 1 .. 2000) . $e . ready());
          }
          elsif ($mode eq 'closelisten') {
            $sel->remove($L); close $L;
            $due{'x'} = [time + 0.2, $heldErr . m1('E', "SERROR\0VERROR\0C57014\0Mcanceling statement due to user request\0\0") . ready(), 0, $main];
          }
          elsif ($mode eq 'fatal') { send_all($main, m1('E', "SFATAL\0VFATAL\0C57P01\0Mterminating connection due to administrator command\0\0")); drop($main) }
          $held = 0;
        }
        drop($s) if $s && exists $buf{$s};
        next;
      }
      # a startup message
      $buf{$s} = substr($buf{$s}, $len); $kind{$s} = 'main'; $main = $s;
      if ($mode eq 'nolisten') { $sel->remove($L); close $L }
      if ($mode eq 'blackhole') { $sel->remove($L); for (1 .. 4) { my $d = IO::Socket::INET->new(PeerAddr => '127.0.0.1', PeerPort => $port, Timeout => 1); push @dummies, $d if $d } }
      send_all($s, m1('R', pack('N', 0)) . m1('S', "client_encoding\0UTF8\0") . (($mode eq 'poolT' || $mode eq 'poolS') ? m1('S', "pgbouncer.pool_mode\0" . ($mode eq 'poolT' ? 'transaction' : 'statement') . "\0") : '') . m1('K', pack('NN', 77, 0x89ABCDEF)) . m1('Z', 'I'));
    }
    next unless $kind{$s} eq 'main';
    # messages: type, length, body; a Sync ends a flight
    my @msgs;
    while (length($buf{$s}) >= 5) {
      my ($t, $l) = unpack('aN', $buf{$s});
      last if length($buf{$s}) < 1 + $l;
      push @{$d{$s}}, substr($buf{$s}, 5, 1) if $t eq 'D';
      if ($t eq 'P') { my ($pn, $psql) = split(/\0/, substr($buf{$s}, 5, $l - 4)); $psql =~ s/\n/ /g; lg('parse ' . $psql) }
      push @msgs, $t; $buf{$s} = substr($buf{$s}, 1 + $l);
      if ($t eq 'X') { lg('end'); drop($s); last }
      if ($t eq 'S' || $t eq 'Q') {
        $queries++; lg("query $queries cancels_open=" . scalar(keys %cancelOpen)); lg("messages " . join("", @msgs));
        my $dk = $d{$s} || []; $d{$s} = [];
        my @fl = ($t eq 'Q') ? @msgs : @msgs[0 .. $#msgs - 1];
        my $a = answer($s, [@fl], [@$dk]); my $ae = answer($s, [grep { $_ ne 'E' } @fl], [@$dk]); @msgs = ();
        if ($mode eq 'endless') {
          my $T = m1('T', pack('n', 1) . "g\0" . pack('NnNnNn', 0, 0, 20, 8, 0xFFFFFFFF, 1));
          send_all($s, m1('1', '') . m1('2', '') . m1('t', pack('n', 0)) . $T);
          $stream{$s} = $s;
        }
        elsif ($mode eq 'late') {
          my $rows = join('', map { m1('D', pack('nNq>', 1, 8, $_)) } 1 .. 40);
          my $T = m1('T', pack('n', 1) . "g\0" . pack('NnNnNn', 0, 0, 20, 8, 0xFFFFFFFF, 1));
          $due{$s} = [time + 0.16, m1('1', '') . m1('2', '') . m1('t', pack('n', 0)) . $T . $rows . m1('C', "SELECT 40\0") . ready(), $queries, $s];
        }
        elsif ($mode eq 'diemid' && $queries == 1) { $dieAt = time + 0.2; $held = 0 }
        elsif ($mode =~ /^(selfend|slowend|slowend15|hangend|nolisten)$/ && $queries == 1) { $due{'q'} = [time + ($ENV{SRV_ANSWER_MS} // 400) / 1000, $a . ready(), $queries, $s] }
        elsif ($mode eq 'untyped' && $queries == 1) {
          send_all($s, m1('1', '') . m1('2', '') . m1('t', pack('nN', 1, 25)) . m1('n', ''));
          $held = 'x'; $heldErr = '';
        }
        elsif ($mode eq 'bigrow' && $queries == 1) {
          my $T = m1('T', pack('n', 1) . "g\0" . pack('NnNnNn', 0, 0, 25, 65535, 0xFFFFFFFF, 1));
          send_all($s, m1('1', '') . m1('2', '') . m1('t', pack('n', 0)) . $T . m1('D', pack('nN', 1, 2000000) . ('x' x 2000000)));
          $held = 'x'; $heldErr = '';
        }
        elsif (($mode =~ /^(late57|lateok|two57|late23)$/) && $queries >= 2) { push @laters, [$a, $ae]; $held = 1 }
        elsif ($mode eq 'hangall') { }
        elsif ($mode eq 'burst') { send_all($s, (m1('N', "SNOTICE\0Mx\0\0")) x 50000 . $a . ready()); lg('answered ' . $queries) }
        elsif ($mode eq 'unasked' && $queries == 1) { send_all($s, $ae . m1('E', "SERROR\0VERROR\0C57014\0Mcanceling statement due to statement timeout\0\0") . ready()) }
        elsif ($mode =~ /^late[AB]$/ && $queries == 4) { lg('fourth'); $due{'q'} = [time + 0.1, m1('E', "SERROR\0VERROR\0C" . ($mode eq 'lateA' ? '0A000' : '26000') . "\0Mcached plan or name\0\0") . ready(), $queries, $s] }
        elsif ($mode eq 'srv57' && $queries == 4) { send_all($s, m1('E', "SERROR\0VERROR\0C57014\0Mcanceling statement due to statement timeout\0\0") . ready()) }
        elsif ($mode eq 'notbad' && $queries == 1) { send_all($s, m1('A', pack('N', 4242) . "c\xFF\0" . "a\xFFb\xC3\xC2\x85\xC3\0") . $a . ready()) }
        elsif ($mode eq 'not57b' && $queries == 1) { send_all($s, notif('c1', 'q1') . notif('c1', 'q2')); $held = $a; $heldErr = $ae }
        elsif ($mode eq 'plain' || $mode eq 'notbad' || $mode =~ /^(late[AB]|srv57)$/ || $mode eq 'poolT' || $mode eq 'poolS' || $queries != ($mode =~ /^(repeat|bind57|bind57s)$/ ? 4 : ($mode eq 'finish2' ? 2 : ($mode =~ /^(late57|lateok|two57|late23)$/ ? 999 : 1)))) { send_all($s, $a . ready()); lg('answered ' . $queries) }
        else { $held = $a; $heldErr = ($mode =~ /^(repeat|bind57|bind57s)$/ ? '' : $ae) }
      }
    }
  }
}
