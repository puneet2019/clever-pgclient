#!/usr/bin/perl
# srv.pl PORT LOG: a scripted server for tests/pool (one process, every connection through select). A client logs in without a password; the name of the database is the SCENE of its connection. Connection n of the server has the
# process id 1000 + n. A statement (it ends with Sync) is answered at once. The reset (a simple query) is answered as the SCENE says, the first one of a scene only: every later one is answered well; scene always-X: each one as X.
#   well      CommandComplete, ReadyForQuery
#   error     an ErrorResponse 42501, ReadyForQuery             block    ReadyForQuery says T, a transaction is open
#   never     nothing at all                                    held     nothing, until somebody logs in to the database "go"
#   half      CommandComplete, the rest as held                 cut      CommandComplete, then the end of the stream
#   status    ParameterStatus, a notice and a notification before the answer and in the middle of it
#   latin     ParameterStatus client_encoding LATIN1 in it      junk     a message of a type that does not exist
#   fatal     FATAL 57P01, the end of the stream                after    a right answer, then FATAL 57P01 and the end of the stream
#   late      a right answer, and a notice, a notification and a ParameterStatus after it
#   latelatin a right answer, and client_encoding LATIN1 after it
#   flood     notices without end, from a process of its own
#   row       a statement is answered with a row (int8 41), and a notification follows its ReadyForQuery in the same write
#   part      as row, but only the first half of the notification; the other half comes in front of the next answer
#   gone      a statement is not answered: the end of the stream
# The question (a simple query without a statement) is answered well, and each one of a scene ask-X as X says:
#   well, never, error, block, cut as above             status   a ParameterStatus, a notice and a notification before and in the answer
#   slow     after 300 ms
# Database "deaf": the login is never answered; "mute": the first statement of all is not; "relearn": the second one of all is not. LOG: "login N SCENE", "reset N SCENE", "end N".
use strict; use warnings; use IO::Socket::INET; use IO::Select;
$SIG{PIPE} = 'IGNORE';
$SIG{CHLD} = 'IGNORE';
my ($port, $log) = @ARGV;
open(my $LG, '>>', $log) or die; select((select($LG), $| = 1)[0]);
my $L = IO::Socket::INET->new(Listen => 64, LocalAddr => '127.0.0.1', LocalPort => $port, ReuseAddr => 1) or die "bind $!";
my $sel = IO::Select->new($L);
my (%buf, %scene, %num, %held, %done, %sock, %rest);
my $count = 0;
sub m1 { my ($t, $b) = @_; $t . pack('N', length($b) + 4) . $b }
sub put { my ($s, $d) = @_; $d = delete($rest{$s}) . $d if defined $rest{$s}; while (length $d) { my $n = syswrite($s, $d); last unless $n; $d = substr($d, $n) } }
sub drop { my $s = shift; print $LG "end $num{$s}\n" if $num{$s}; $sel->remove($s); delete $_->{$s} for (\%buf, \%scene, \%num, \%held, \%sock, \%rest); close $s }
sub ready { m1('Z', $_[0] // 'I') }
sub tag { m1('C', "$_[0]\0") }
sub err { my ($sev, $code, $text) = @_; m1('E', "S$sev\0V$sev\0C$code\0M$text\0\0") }
sub status { m1('S', "$_[0]\0$_[1]\0") }
my $notice = m1('N', "SNOTICE\0VNOTICE\0C00000\0Mfor the last user\0\0");
my $notif = m1('A', pack('N', 4242) . "last\0user\0");
my $rowdesc = m1('T', pack('n', 1) . "v\0" . pack('NnNnNn', 0, 0, 20, 8, 0xFFFFFFFF, 1));
my $datarow = m1('D', pack('nN', 1, 8) . pack('NN', 0, 41));
sub ask1 {
  my $s = shift;
  my $sc = $scene{$s};
  print $LG "ask $num{$s} $sc\n";
  my $k = $sc =~ /^ask-(.*)/ ? $1 : 'well';
  my $i = m1('I', '');
  if ($k eq 'error') { put($s, err('ERROR', '57014', 'canceling statement') . ready()) }
  elsif ($k eq 'block') { put($s, $i . ready('T')) }
  elsif ($k eq 'never') { }
  elsif ($k eq 'cut') { drop($s) }
  elsif ($k eq 'status') { put($s, status('application_name', 'x') . $notice . $i . $notif . status('TimeZone', 'UTC') . ready()) }
  elsif ($k eq 'slow') { select(undef, undef, undef, 0.3); put($s, $i . ready()) }
  else { put($s, $i . ready()) }
}
sub reset1 {
  my $s = shift;
  my $sc = $scene{$s};
  print $LG "reset $num{$s} $sc\n";
  my $k = $sc;
  if ($sc =~ /^always-(.*)/) { $k = $1 } elsif ($done{$sc}++) { $k = 'well' }
  my $ok = tag('DISCARD ALL') . ready();
  if ($k eq 'error') { put($s, err('ERROR', '42501', 'not allowed') . ready()) }
  elsif ($k eq 'block') { put($s, tag('DISCARD ALL') . ready('T')) }
  elsif ($k eq 'never') { }
  elsif ($k eq 'flood') { my $p = fork(); if (defined $p && !$p) { close $L; my $d = $notice x 2000; while (1) { syswrite($s, $d) or last } require POSIX; POSIX::_exit(0) } }
  elsif ($k eq 'held') { $held{$s} = $ok }
  elsif ($k eq 'half') { put($s, tag('DISCARD ALL')); $held{$s} = ready() }
  elsif ($k eq 'cut') { put($s, tag('DISCARD ALL')); drop($s) }
  elsif ($k eq 'status') { put($s, status('application_name', 'x') . $notice . $notif . tag('DISCARD ALL') . $notif . status('TimeZone', 'UTC') . $notice . ready()) }
  elsif ($k eq 'latin') { put($s, status('client_encoding', 'LATIN1') . $ok) }
  elsif ($k eq 'junk') { put($s, m1('y', 'what') . $ok) }
  elsif ($k eq 'fatal') { put($s, err('FATAL', '57P01', 'terminating connection')); drop($s) }
  elsif ($k eq 'after') { put($s, $ok . err('FATAL', '57P01', 'terminating connection')); drop($s) }
  elsif ($k eq 'late') { put($s, $ok . $notice . $notif . status('application_name', 'y')) }
  elsif ($k eq 'latelatin') { put($s, $ok . status('client_encoding', 'LATIN1')) }
  else { put($s, $ok) }
}
while (1) {
  for my $s ($sel->can_read(5)) {
    if ($s == $L) { my $c = $L->accept or next; $sel->add($c); $buf{$c} = ''; $sock{$c} = $c; next }
    my $n = sysread($s, my $d, 65536);
    if (!$n) { drop($s); next }
    $buf{$s} .= $d;
    if (!exists $scene{$s}) {
      next if length($buf{$s}) < 8;
      my $len = unpack('N', $buf{$s});
      next if length($buf{$s}) < $len;
      my @kv = split /\0/, substr($buf{$s}, 8, $len - 8);
      my %p = @kv[0 .. (@kv & ~1) - 1];
      $buf{$s} = substr($buf{$s}, $len);
      $scene{$s} = $p{database} // '';
      $num{$s} = ++$count;
      print $LG "login $num{$s} $scene{$s}\n";
      next if $scene{$s} eq 'deaf';
      if ($scene{$s} eq 'go') { for my $h (keys %held) { put($sock{$h}, $held{$h}) } %held = () }
      put($s, m1('R', pack('N', 0)) . status('client_encoding', 'UTF8') . m1('K', pack('NN', 1000 + $num{$s}, 7)) . ready());
    }
    my $o = '';
    while (length($buf{$s}) >= 5) {
      my ($t, $len) = unpack('aN', $buf{$s});
      my $body = substr($buf{$s}, 5, $len - 4);
      $buf{$s} = substr($buf{$s}, 1 + $len);
      if ($t eq 'P') { $o .= m1('1', '') } elsif ($t eq 'B') { $o .= m1('2', '') } elsif ($t eq 'D') { $o .= m1('t', pack('n', 0)) if $body =~ /^S/; $o .= $scene{$s} =~ /^(row|part)$/ ? $rowdesc : m1('n', '') } elsif ($t eq 'E') { $o .= $scene{$s} =~ /^(row|part)$/ ? $datarow . tag('SELECT 1') : tag('SET') } elsif ($t eq 'C') { $o .= m1('3', '') }
      elsif ($t eq 'S') { if ($scene{$s} eq 'mute' && !$done{mute}++) { $o = ''; next } if ($scene{$s} eq 'relearn' && ++$done{relearn} == 2) { $o = ''; next } if ($scene{$s} eq 'gone') { drop($s); last } put($s, $o . ready() . ($scene{$s} eq 'row' ? $notif : $scene{$s} eq 'part' ? substr($notif, 0, 9) : '')); $rest{$s} = substr($notif, 9) if $scene{$s} eq 'part'; $o = '' }
      elsif ($t eq 'Q') { $body eq "\0" ? ask1($s) : reset1($s); last if !exists $buf{$s} }
      elsif ($t eq 'X') { drop($s); last }
    }
  }
}
