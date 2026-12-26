#!/usr/bin/perl
# srv7.pl PORT MODE: a scripted server for a failure in an early piece of a long series (tests/seriesx). It answers like a server that
# buffers its answers until a Flush or a Sync (so that the order of events is certain): Parse, Bind, Describe and Execute get their replies (INSERT 0 1), and
# the 4th Execute of the connection is answered with an ErrorResponse (23505). Then the server does not read for one second (the client is still
# sending later pieces). MODE fatal: the 3rd Execute is answered with a FATAL and the connection ends; MODE beginfail: the 1st Execute (the BEGIN of begin()) fails with 25001. MODE batch: it then skips everything up to the Sync, whose ReadyForQuery ends it; MODE pipeline: it skips up to the next Sync only,
# and goes on with the next statement. It prints the number of Execute messages that arrived, at the end of each Sync.
use strict; use warnings; use IO::Socket::INET; use Time::HiRes qw(sleep);
$| = 1; $SIG{PIPE} = 'IGNORE'; $SIG{CHLD} = 'IGNORE';
my ($port, $mode) = @ARGV;
my $L = IO::Socket::INET->new(LocalAddr=>'127.0.0.1', LocalPort=>$port, Listen=>8, ReuseAddr=>1) or die "listen $!";
sub m1 { my ($t, $b) = @_; $t . pack('N', length($b) + 4) . $b }
sub par { m1('S', "$_[0]\0$_[1]\0") }
sub err { m1('E', "SERROR\0VERROR\0C$_[0]\0M$_[1]\0\0") }
my $LOGIN = m1('R', pack('N', 0)) . par('client_encoding', 'UTF8') . m1('K', pack('NN', 1, 2)) . m1('Z', 'I');
sub rdn { my ($s, $n) = @_; my $b = ''; while (length($b) < $n) { my $r = sysread($s, $b, $n - length($b), length $b); return undef unless $r } $b }
while (1) {
  my $s = $L->accept or next;
  if (fork) { close $s; next }
  close $L; setsockopt($s, 6, 1, 1);
  my $h = rdn($s, 4) // exit; my $b = rdn($s, unpack('N', $h) - 4) // exit;
  syswrite($s, $LOGIN);
  my ($execs, $skip, $out, $failed) = (0, 0, '', 0);
  while (1) {
    my $hd = rdn($s, 5) // exit; my ($t, $l) = unpack('aN', $hd);
    my $body = $l > 4 ? rdn($s, $l - 4) // exit : ''; exit if $t eq 'X';
    if ($t eq 'P') { $out .= m1('1', '') unless $skip }
    elsif ($t eq 'B') { $out .= m1('2', '') unless $skip }
    elsif ($t eq 'D') { $out .= m1('t', pack('n', 0)) . m1('n', '') unless $skip }
    elsif ($t eq 'E') {
      $execs++;
      unless ($skip) {
        if ($mode eq 'eof3err' && $execs == 2) { $out .= err('22012', 'division by zero'); $skip = 1; next }
        if ($mode eq 'eof2' && $execs == 2) { $out .= err('22012', 'division by zero'); syswrite($s, $out); shutdown($s, 1); while (sysread($s, my $junk, 65536)) { } exit }
        if ($mode eq 'eof3part' && $execs == 3) { $out .= m1('1', '') . "2\0\0"; syswrite($s, $out); shutdown($s, 1); while (sysread($s, my $junk, 65536)) { } exit }
        if ($mode eq 'eof3part' && $execs == 2) { $out .= err('22012', 'division by zero'); $skip = 1; next }
        if (($mode eq 'eof3' || $mode eq 'eof3err') && $execs == 3) { syswrite($s, $out); shutdown($s, 1); while (sysread($s, my $junk, 65536)) { } exit }
        if ($mode eq 'fatalrst' && $execs == 3) {
          # a FATAL and the end of the connection at once, with the client's later pieces still unread (the kernel resets the connection)
          $out .= m1('E', "SFATAL\0VFATAL\0C57P01\0Mterminating connection due to administrator command\0\0"); syswrite($s, $out); exit
        }
        if ($mode eq 'fatal' && $execs == 3) {
          # a FATAL error and the end of the connection, while the client is still sending
          $out .= m1('E', "SFATAL\0VFATAL\0C57P01\0Mterminating connection due to administrator command\0\0"); syswrite($s, $out); shutdown($s, 1); while (sysread($s, my $junk, 65536)) { } exit
        }
        if ($mode eq 'beginfail' && $execs == 1) { $out .= err('25001', 'BEGIN failed'); $skip = 1; syswrite($s, $out); $out = ''; next }
        if (($mode eq 'batch' || $mode eq 'pipeline') && $execs == 4) { $out .= err('23505', 'duplicate key'); $skip = 1; $failed = 1; syswrite($s, $out); $out = ''; sleep 1.0 }
        else { $out .= m1('C', "INSERT 0 1\0") }
      }
    }
    elsif ($t eq 'H') { syswrite($s, $out); $out = '' }
    elsif ($t eq 'S') {
      $skip = 0; $out .= m1('Z', 'I'); syswrite($s, $out); $out = '';
      print "sync after $execs executes\n";
    }
  }
}
