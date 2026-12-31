#!/usr/bin/perl
# gate.pl PORT PGPORT DIR: stands between the client and PostgreSQL and writes down what the client sends. A statement that has /*gate:NAME[:N]*/ in its text is a question when a Flush stands behind its Parse and no
# Bind: the gate reads the server's whole answer (to NoData, RowDescription or an error), does what NAME says, and passes the answer on only then. So what NAME does has happened between the two flights.
#   (gateN: only the N-th question of this connection with that text)
#   log       nothing
#   sleep:N   waits N ms
#   stop:N    stops the client (DIR/bin) for N ms, and passes the answer on before it goes on: the time of a call is over when it finds the answer
#   slow:N    no question: the last Sync of the flight behind it is passed on N ms after the answers to what stands before it
#   run:N     runs DIR/runN.sh and waits for its end
#   cancel    waits until a CancelRequest has come, was passed on to PostgreSQL and its connection has ended. A request that comes before the question was answered waits for that
#   late:N    a CancelRequest is taken and its connection is held open for N ms
#   up:N      the client's bytes, from the one on that begins the statement: N of them are passed on, then both connections are closed; down:N the same with the server's bytes
#   lie:N     the answer is another one: see lies()
#   odd:N     behind the question: the last of two ReadyForQuery that stand together gets an error in front
#   cut:K-N   the lie K, and of it only N bytes, then the end of the stream
# Every connection leaves lines in DIR/wire: NAME and the messages of the client from the marked statement on, each by its letter; P with (n) for a named statement and [types], a type of the database as +.
use strict; use warnings; use IO::Socket::INET; use IO::Select; use Time::HiRes qw(sleep time);
$SIG{CHLD} = 'IGNORE'; $SIG{PIPE} = 'IGNORE'; my ($port, $pg, $dir) = @ARGV;
my $L = IO::Socket::INET->new(Proto => 'tcp', LocalAddr => '127.0.0.1', LocalPort => $port, ReuseAddr => 1, Listen => 64) or die $!;
sub m1 { my ($t, $b) = @_; $t . pack('N', length($b) + 4) . $b }
sub touch { open my $h, '>', "$dir/$_[0]" or die; close $h }
sub until_there { my ($f) = @_; for (1 .. 3000) { return if -e "$dir/$f"; sleep 0.005 } die "no $f" }
sub wr { my ($s, $d) = @_; my $o = 0; while ($o < length $d) { my $w = syswrite($s, $d, length($d) - $o, $o); return 0 unless defined $w; $o += $w } 1 }
my $Z = m1('Z', 'I'); my $ok1 = m1('1', ''); my $no = m1('n', '');
sub types { m1('t', pack('n', scalar @_) . pack('N*', @_)) }
sub err { m1('E', "S$_[0]\0V$_[0]\0C$_[1]\0Mthe gate says so\0\0") }
# the answers that are not true, for a statement with an int8 and a list of float8 (oids 20, 1022)
sub lies { my ($k) = @_; my $row = m1('D', pack('nN', 1, 1) . 'x');
  return ($ok1 . types(20) . $no, $ok1 . types() . $no, $ok1 . types(20, 1022, 23) . $no, $ok1 . m1('t', pack('nN', 2, 20)) . $no, $ok1 . $row, $ok1 . types(20, 1022) . $row, $ok1 . $Z, $ok1 . types(20, 1022) . $Z,
    $ok1 . types(20, 1022) . $no . $Z, $ok1 . types(20, 1022) . m1('C', "INSERT 0 1\0"), $ok1 . types(20, 1022) . $no . m1('2', ''), $ok1 . $no, $ok1 . types(20, 1022) . $no . err('ERROR', '22012'), err('FATAL', '57P01'),
    $ok1 . types(20, 1022) . $no . err('FATAL', '57P01'), $ok1 . types(20, 1022) . types(20, 1022) . $no, m1('t', "\0") . $no, m1('E', ''), $ok1 . m1('t', pack('n', 65535)) . $no)[$k] }
while (1) {
  my $c = $L->accept or next; next if fork; close $L;
  my $buf = ''; while (length $buf < 8) { exit unless sysread($c, $buf, 65536, length $buf) }
  my ($len, $code) = unpack('NN', $buf);
  my $s = IO::Socket::INET->new(PeerAddr => "127.0.0.1:$pg", Proto => 'tcp') or exit;
  setsockopt($_, 6, 1, 1) for $c, $s;
  if ($code == 80877102) {
    if (-e "$dir/late") { open my $h, '<', "$dir/late"; my $ms = <$h>; touch('taken'); sleep $ms / 1000; exit }
    until_there('held') if -e "$dir/wait";
    wr($s, $buf); my $x; sysread($s, $x, 1); close $s; close $c; touch('cancelled'); exit }
  wr($s, $buf); my ($name, $n, $wire, $q) = ('', '', '', ''); my ($cb, $sb) = ('', ''); my $left; my $way = ''; my $lied = 0; my $odd = ''; my $nth = 0;
  # (a question behind a BEGIN is answered in a transaction)
  my $tx = 'I';
  my $end = sub { if ($name ne '') { open my $h, '>>', "$dir/wire"; syswrite($h, "$name" . ($n ne '' ? ":$n" : '') . " $wire\n"); close $h } exit };
  # a message of the client for the line
  my $note = sub { my ($t, $b) = @_;
    if ($t eq 'P') { my ($st, $sql, $rest) = unpack('Z*Z*a*', $b); my @o = unpack('n/N*', $rest); return $wire .= 'P' . ($st ne '' ? '(n)' : '') . '[' . join(',', map { $_ >= 16384 ? '+' : $_ } @o) . ']' }
    $wire .= $t; };
  my $sel = IO::Select->new($c, $s);
  while (1) { for my $h ($sel->can_read) { my $r = sysread($h, my $d, 65536); $end->() unless $r;
      if ($h == $s) {
        if ($name eq 'odd' && $q eq '') { $odd .= $d; $d = ''; my $two = $Z . $Z; next unless $odd =~ /\Q$two\E$/; $d = substr($odd, 0, -6) . err('ERROR', '22012') . $Z; $odd = '' }
        if ($way eq 'down') { if (length $d >= $left) { wr($c, substr($d, 0, $left)); $end->() } $left -= length $d }
        # the answer to a question
        if ($q ne '') { $sb .= $d; my ($at, $whole) = (0, 0);
          while (length($sb) >= $at + 5) { my ($t, $l) = unpack('aN', substr($sb, $at, 5)); last if length($sb) < $at + 1 + $l; $at += 1 + $l; $whole = 1 if $q eq "S" ? $t eq "Z" : $t =~ /[nTE]/ }
          next unless $whole; $d = $sb; $sb = ''; my $z = $q eq 'S' ? $Z : ''; $q = ''; $lied = 1 if $name eq 'lie' || $name eq 'cut';
          my $b0 = $tx eq 'T' ? $ok1 . m1('2', '') . m1('C', "BEGIN\0") : '';
          if ($name eq 'stop') { local $SIG{CHLD} = 'DEFAULT'; open my $f, '<', "$dir/bin" or die; my $bin = <$f>; system('pkill', '-STOP', '-f', "^$bin ") == 0 or touch('runfailed'); sleep $n / 1000; wr($c, $d); $d = ''; system('pkill', '-CONT', '-f', "^$bin ") }
          elsif ($name eq 'sleep') { sleep $n / 1000 } elsif ($name eq 'run') { local $SIG{CHLD} = 'DEFAULT'; system("bash", "$dir/run$n.sh") == 0 or touch('runfailed') }
          elsif ($name eq 'cancel') { touch('held'); until_there('cancelled') }
          elsif ($name eq 'late') { until_there('taken') }
          elsif ($name eq 'lie') { $d = $b0 . lies($n) . $z } elsif ($name eq 'cut') { my ($k, $m) = split /-/, $n; my $a = lies($k); if ($m < length $a) { wr($c, $b0 . substr($a, 0, $m)); shutdown($c, 1); 1 while sysread($c, my $z, 65536); $end->() } $d = $b0 . $a . $z } }
        $end->() unless wr($c, $d);
      } else { $cb .= $d; my ($at, $asks, $bind) = (0, 0, 0);
        my $wait = '';
        while (length($cb) >= $at + 5) { my ($t, $l) = unpack('aN', substr($cb, $at, 5)); last if length($cb) < $at + 1 + $l; my $b = substr($cb, $at + 5, $l - 4); $at += 1 + $l;
          $tx = 'T' if $t eq 'P' && $b =~ /^\0BEGIN\0/;
          if ($t eq 'P' && $b =~ m{/\*gate:(\w+)(?::([\d-]+))?\*/}) { my ($a, $m) = ($1, $2 // ''); if ($name eq '') { ($name, $n) = ($a, $m); if ($a eq 'up' || $a eq 'down') { ($way, $left) = ($a, $m) } } $asks = 1; $bind = 0 }
          if ($t eq 'P' && $name eq '' && $b =~ m{/\*gate(\d):(\w+)(?::([\d-]+))?\*/}) { $wait = [$1, $2, $3 // '']; $asks = 1; $bind = 0 }
          if ($wait && $t =~ /[HS]/ && !$bind) { if (++$nth == $wait->[0]) { ($name, $n) = ($wait->[1], $wait->[2]); ($way, $left) = ($name, $n) if $name eq 'up' || $name eq 'down' } $wait = '' }
          $asks = 0 if $name eq '' && !$wait;
          $note->($t, $b) if $name ne ''; $bind = 1 if $t eq 'B'; $q = $t if $t =~ /[HS]/ && $asks && !$bind; wr($c, m1('Z', $tx)) if $lied && $t eq 'S' }
        $cb = substr($cb, $at);
        if ($way eq 'up') { if (length $d >= $left) { wr($s, substr($d, 0, $left)); shutdown($s, 1); $end->() } $left -= length $d }
        if ($name eq 'slow' && $bind && !$nth++) { wr($s, substr($d, 0, -5)); $d = substr($d, -5); my $x = ''; while ($x !~ /\Q$Z\E$/) { sysread($s, $x, 65536, length $x) or last } wr($c, $x); sleep $n / 1000 }
        # the server hears nothing of what follows a lie
        $end->() unless $lied || wr($s, $d);
      } } } }
