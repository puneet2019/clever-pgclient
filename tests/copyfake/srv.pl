#!/usr/bin/perl
# srv.pl PORT DIR: a scripted server for COPY FROM, and a judge of what the client sends. The user name is SCRIPT:N:KEY; when a COPY has started the script answers it.
#   E:N   an error 22P02 after N bytes of CopyData messages (0: at once), then everything is dropped up to the Sync
#   B:0   CopyInResponse and the error in one piece
#   P:N   after N bytes the server does not read, sends 8 MiB of notices, then reads on and takes the COPY; Q:N the same, with an error behind the notices
#   A:N   an error 42P01 instead of CopyInResponse, N ms late
#   D:N   after N bytes the server does not read any more, until SELECT 'go KEY' on another connection; then it reads to the end of the stream
#   C:0   CommandComplete, C:1 ReadyForQuery, C:2 CopyDone, C:3 a DataRow while the client sends data
#   F:N   the end was read (CopyDone, Sync), and then: 0 COPY 3 and a FATAL; 1 a FATAL alone; 2 COPY 3 and the end of the stream; 3 COPY 3 and an ERROR 23505; 4 COPY 3 and silence;
#         5 a FATAL with field S only (PgBouncer) behind COPY 3; 6 an ERROR 23505 and then a FATAL; 7 an ERROR 23505 and the end of the stream
#   W:N   good, but slow: N ms before each message of data is read
#   R:N   after N bytes of data a pause of 0.1 s (the client has looked and waits for its program), a FATAL 57P01 and a reset: the client's next send fails
#   K:N   a FATAL 57P01 after N bytes of data; O:0 CopyOutResponse instead of CopyInResponse; S:0 a setting, a notice and a notification among the data, then good
#   G:0   good
#   T:N   typed rows (the question INSERT .. RETURNING "id", "x" is described as int8 and text): 0 good, the binary format is read and judged here; 1 a CopyInResponse of three columns; 2 one of the text format; 3 no
#         description of the columns; 4 an error 22P02 after 100,000 bytes
#   U:N   COPY TO: the client must wait for the CopyOutResponse with its Sync. The data are three rows of four bytes: 0 one piece for each; 1 pieces that are no rows, empty ones among them;
#         2 the whole stream byte by byte; 3 CommandComplete without CopyDone; 4 ReadyForQuery without the end; 5 an error 22012 behind two rows; 6 a FATAL 57P01 there; 7 an error 23505 behind the end;
#         8 a notice, a setting and a notification among the rows; 9 CopyInResponse among them; 10 a DataRow among them; 11 the stream ends inside a piece; 12 rows without end, whatever comes; 13 silence behind two rows
#   V:0   the BEGIN is refused
# Every connection leaves one line in DIR/KEY: `copies N syncs N end 0|1 wrong TEXT`. end: did a byte of the end (CopyDone) arrive? wrong: a Sync or a foreign message while the server
# reads data, a letter that is none (a message was cut), COPY data to a server at rest. SELECT 'last KEY' answers with that line (it waits for it).
use strict; use warnings; use IO::Socket::INET; use IO::Select; use Socket; use Time::HiRes qw(sleep time);
$SIG{CHLD} = 'IGNORE'; $SIG{PIPE} = 'IGNORE'; my ($port, $dir) = @ARGV;
# small buffers, as a real network has them: the client's sends block (tests/kill/cut.pl, CUT_SMALL)
my $L = IO::Socket::INET->new(Proto => 'tcp', ReuseAddr => 1) or die $!;
setsockopt($L, 6, 2, 536) or die $!; setsockopt($L, SOL_SOCKET, SO_RCVBUF, 4096) or die $!;
bind($L, sockaddr_in($port, inet_aton('127.0.0.1'))) or die "bind $!"; listen($L, 64) or die $!;
sub m1 { my ($t, $b) = @_; $t . pack('N', length($b) + 4) . $b }
sub err { my ($sev, $code, $text) = @_; m1('E', "S$sev\0V$sev\0C$code\0M$text\0\0") }
my ($s, $key, $buf, $wrong, $syncs, $copies, $end) = (undef, '', '', '', 0, 0, 0); my $slow = 0; my $body;
sub note { open my $h, '>', "$dir/$key.t" or die; print $h "copies $copies syncs $syncs end $end wrong $wrong\n"; close $h; rename "$dir/$key.t", "$dir/$key" }
sub done { note(); exit }
sub wr { my $d = join '', @_; my $o = 0; while ($o < length $d) { my $w = syswrite($s, $d, length($d) - $o, $o); done() unless defined $w; $o += $w } }
sub more { my $n = sysread($s, $buf, 65536, length $buf); done() unless $n }
sub msg { more() while length $buf < 5; my ($t, $l) = unpack('aN', $buf);
  if ($t !~ /[PBDEHSXQCdcf]/ || $l < 4) { $wrong .= " a cut message"; done() } more() while length $buf < 1 + $l; my $b = substr($buf, 5, $l - 4); substr($buf, 0, 1 + $l) = ''; return ($t, $b) }
my $Z = m1('Z', 'I');
# everything is dropped up to the Sync, as after an error
sub drop { while (1) { my ($t) = msg(); $end = 1 if $t eq 'c'; if ($t eq 'S') { $syncs++; wr($Z); return } } }
# reads the COPY: n bytes of CopyData messages, or to its end (undef); true when the end was read
sub take { my ($n) = @_; my $got = 0; while (!defined $n || $got < $n) { sleep $slow / 1000 if $slow; my ($t, $b) = msg();
    if ($t eq 'd') { $got += 5 + length $b; $body .= $b if defined $body } elsif ($t eq 'c') { $end = 1; return 1 } elsif ($t eq 'f') { wr(err('ERROR', '57014', 'COPY from stdin failed')); drop(); return 2 }
    elsif ($t eq 'S') { $wrong .= ' a Sync while the server reads'; done() } elsif ($t ne 'H') { $wrong .= " $t while the server reads"; done() } } return 0 }
sub finish { my ($t) = msg(); if ($t ne 'S') { $wrong .= " $t behind the end"; done() } $syncs++ }
sub good { my $r = take(undef); return if $r == 2; finish(); wr(m1('C', "COPY 3\0"), $Z) }
# reads what came as typed rows of an int8 and a text: how many; the head, each row and the two bytes of -1 must be there and nothing behind them
sub rows { my $h = "PGCOPY\n\xFF\r\n\0" . "\0" x 8; if (substr($body, 0, 19) ne $h) { $wrong .= ' no head of the binary format'; return 0 } my ($at, $n) = (19, 0);
  while (1) { if (length($body) < $at + 2) { $wrong .= ' the data has no end'; return $n } my $c = unpack('n', substr($body, $at, 2)); $at += 2;
    if ($c == 65535) { $wrong .= ' bytes behind the end of the data' if $at != length $body; return $n } if ($c != 2) { $wrong .= " a row of $c values"; return $n }
    my $l = unpack('N', substr($body, $at, 4)); if ($l != 8) { $wrong .= " an int8 of $l bytes"; return $n } my $l2 = unpack('N', substr($body, $at + 12, 4)); $at += 16 + $l2; $n++ } }
sub typed { my ($n) = @_; my $c = $n == 1 ? 3 : 2; my $f = $n == 2 ? 0 : 1; wr(m1('G', pack('C', $f) . pack('n*', $c, ($f) x $c)));
  if ($n == 4) { return if take(100000); wr(err('ERROR', '22P02', 'bad value')); return drop() }
  $body = ''; my $r = take(undef); if ($r != 2) { finish(); wr(m1('C', 'COPY ' . rows() . "\0"), $Z) } $body = undef }
sub sends { my ($n) = @_; my ($R1, $R2, $R3) = map { m1('d', $_) } "1\t2\n", "3\t4\n", "5\t6\n"; my $H = m1('H', "\0" . pack('nnn', 2, 0, 0)); my $E = m1('c', '') . m1('C', "COPY 3\0");
  # nothing may have come yet: no Sync before it is known which way the COPY goes
  if (length $buf || IO::Select->new($s)->can_read(0.03)) { my ($t) = msg(); $wrong .= " $t before the CopyOutResponse"; done() }
  my $good = sub { wr(@_); finish(); wr($Z) };
  return $good->($H, $R1, $R2, $R3, $E) if $n == 0;
  return $good->($H, m1('d', ''), m1('d', "1"), m1('d', "\t2\n3\t"), m1('d', ''), m1('d', "4\n5\t6"), m1('d', "\n"), m1('d', ''), $E) if $n == 1;
  if ($n == 2) { my $k = 0; for (split //, $H . $R1 . $R2 . $R3 . $E) { wr($_); sleep 0.002 } finish(); for (split //, $Z) { wr($_); sleep 0.002 } return }
  return $good->($H, $R1, $R2, $R3, m1('C', "COPY 3\0")) if $n == 3;
  return $good->($H, $R1, $R2) if $n == 4;
  return $good->($H, $R1, $R2, err('ERROR', '22012', 'division by zero')) if $n == 5;
  if ($n == 6) { wr($H, $R1, $R2, err('FATAL', '57P01', 'terminating connection')); finish(); done() }
  if ($n == 7) { wr($H, $R1, $R2, $R3, $E); finish(); wr(err('ERROR', '23505', 'duplicate key'), $Z); return }
  return $good->($H, $R1, m1('N', "SNOTICE\0VNOTICE\0C00000\0Mhello\0\0"), $R2, m1('S', "application_name\0x\0"), m1('A', pack('N', 7) . "ch\0pay\0"), $R3, $E) if $n == 8;
  if ($n == 9 || $n == 10) { wr($H, $R1, $R2, $n == 9 ? m1('G', "\0" . pack('nnn', 2, 0, 0)) : m1('D', pack('nNa', 1, 1, 'x')), $R3, $E); finish(); wr($Z); return }
  if ($n == 11) { wr($H, $R1, $R2, substr($R3, 0, 7)); finish(); done() }
  if ($n == 12) { wr($H); finish(); my $x = $R1 x 1000; wr($x) while 1 }
  wr($H, $R1, $R2); finish(); while (1) { my $r = sysread($s, $buf, 65536); done() unless $r } }
sub copy { my ($k, $n) = @_; $copies++; $end = 0; my $G = m1('G', "\0" . pack('nnn', 2, 0, 0));
  return sends($n) if $k eq 'U';
  if ($k eq 'A') { sleep $n / 1000; wr(err('ERROR', '42P01', 'no such table')); return drop() }
  if ($k eq 'O') { wr(m1('H', "\0" . pack('nnn', 2, 0, 0)), m1('d', "1\t2\n") x 3); while (1) { my ($t) = msg(); $wrong .= " $t behind a COPY TO" if $t ne 'X' } }
  $slow = $k eq 'W' ? $n : 0; return typed($n) if $k eq 'T';
  if ($k eq 'B') { wr($G . err('ERROR', '22P02', 'bad value')); return drop() }
  wr($G);
  if ($k eq 'E') { return if $n && take($n); wr(err('ERROR', '22P02', 'bad value')); return drop() }
  if ($k eq 'P' || $k eq 'Q') { return finish() if take($n); my $x = m1('N', "SNOTICE\0VNOTICE\0C00000\0M" . ('n' x 1000) . "\0\0") x 64; wr($x) for 1 .. 128;
    if ($k eq 'Q') { wr(err('ERROR', '22P02', 'bad value')); return drop() } return good() }
  if ($k eq 'D') { take($n); for (1 .. 6000) { last if -e "$dir/go.$key"; sleep 0.01 }
    # to the end of the stream; a message that is not whole is no fault here, the client has given up
    while (1) { my $r = sysread($s, $buf, 65536, length $buf); last unless $r }
    while (length $buf) { my $t = substr($buf, 0, 1); if ($t eq 'c') { $end = 1; last } last if length $buf < 5; my $l = unpack('N', substr($buf, 1, 4)); last if length $buf < 1 + $l; substr($buf, 0, 1 + $l) = '' } done() }
  if ($k eq 'C') { take(1); wr($n == 0 ? m1('C', "COPY 3\0") : $n == 1 ? $Z : $n == 2 ? m1('c', '') : m1('D', pack('nN', 1, 0))); while (1) { my ($t) = msg(); $end = 1 if $t eq 'c' } }
  if ($k eq 'K') { take($n); wr(err('FATAL', '57P01', 'terminating connection')); done() }
  if ($k eq 'R') { take($n); sleep 0.1; wr(err('FATAL', '57P01', 'terminating connection')); note(); setsockopt($s, SOL_SOCKET, SO_LINGER, pack('ii', 1, 0)); close $s; exit }
  if ($k eq 'S') { take(1); wr(m1('S', "application_name\0x\0"), m1('N', "SNOTICE\0VNOTICE\0C00000\0Mhello\0\0"), m1('A', pack('N', 7) . "ch\0pay\0")); return good() }
  if ($k eq 'F') { return if take(undef) == 2; finish(); my $C = m1('C', "COPY 3\0"); my $B = m1('E', "SFATAL\0C08P01\0Mserver conn crashed?\0\0");
    if ($n == 0) { wr($C, err('FATAL', '57P01', 'terminating connection')); done() } if ($n == 1) { wr(err('FATAL', '57P01', 'terminating connection')); done() }
    if ($n == 2) { wr($C); done() } if ($n == 3) { wr($C, err('ERROR', '23505', 'duplicate key'), $Z); return }
    if ($n == 4) { wr($C); while (1) { my $r = sysread($s, $buf, 65536); done() unless $r } }
    if ($n == 5) { wr($C, $B); done() } if ($n == 7) { wr(err('ERROR', '23505', 'duplicate key')); done() } wr(err('ERROR', '23505', 'duplicate key'), err('FATAL', '57P01', 'terminating connection')); done() }
  return good() }
while (1) { $s = $L->accept or next; if (fork) { close $s; next } close $L; setsockopt($s, 6, 1, 1);
  while (length $buf < 8) { my $n = sysread($s, $buf, 65536, length $buf); exit unless $n }
  exit if unpack('N', substr($buf, 4, 4)) == 80877102;    # a cancel: nothing happens
  while (length $buf < unpack('N', $buf)) { my $n = sysread($s, $buf, 65536, length $buf); exit unless $n }
  my %p = split /\0/, substr($buf, 8, unpack('N', $buf) - 8); $buf = ''; my ($k, $n, $kk) = split /:/, $p{user}; $key = $kk // 'x';
  wr(m1('R', pack('N', 0)), m1('S', "client_encoding\0UTF8\0"), m1('K', pack('NN', 1, 2)), $Z); my $sql = ''; my %names;
  while (1) { my ($t, $b) = msg();
    if ($t eq 'P') { my ($name, $q) = split /\0/, $b; $names{$name} = $sql = $q; wr(m1('1', '')) }
    elsif ($t eq 'B') { my (undef, $name) = split /\0/, $b, 3; $sql = $names{$name} if exists $names{$name}; wr(m1('2', '')) }
    elsif ($t eq 'D') { wr(m1('t', pack('n', 0)), $sql =~ /^SELECT '/ ? m1('T', pack('n', 1) . "c\0" . pack('NnNnNn', 0, 0, 25, 0xffff, 0xffffffff, 1)) : $sql =~ /^INSERT INTO \S+ DEFAULT VALUES RETURNING "/ && $n != 3 ? m1('T', pack('n', 2) . "id\0" . pack('NnNnNn', 0, 0, 20, 8, 0xffffffff, 0) . "x\0" . pack('NnNnNn', 0, 0, 25, 0xffff, 0xffffffff, 0)) : m1('n', '')) }
    elsif ($t eq 'E') { if ($k eq 'V' && $sql eq 'BEGIN') { wr(err('ERROR', '53200', 'out of memory')); drop() }
      elsif ($sql =~ /^COPY/) { my ($h) = msg(); if ($h ne 'H') { $wrong .= " $h behind the Execute of a COPY"; done() } copy($k, $n) }
      elsif ($sql =~ /^SELECT '(go|last) (\S+)'/) { my ($w, $of) = ($1, $2); my $a = 'nothing'; if ($w eq 'go') { open my $h, '>', "$dir/go.$of"; close $h; $a = 'gone' }
        else { for (1 .. 1500) { if (open my $h, '<', "$dir/$of") { $a = <$h>; chomp $a; last } sleep 0.01 } } wr(m1('D', pack('nN', 1, length $a) . $a), m1('C', "SELECT 1\0")) }
      else { wr(m1('C', "SELECT 0\0")) } }
    elsif ($t eq 'S') { wr($Z) } elsif ($t eq 'C') { wr(m1('3', '')) } elsif ($t eq 'X') { done() } elsif ($t ne 'H') { $wrong .= " $t to a server at rest"; done() } } }
