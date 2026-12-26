# px.pl LPORT DPORT LOG [DELAY_MS]: a proxy that counts what a client sends. Every connection is forwarded in both directions, each chunk after DELAY_MS milliseconds (0: at once). For every
# connection that ends it appends one line to LOG: `app NAME flush F sync S parse P turns T bytes B`: the Flush, Sync and Parse messages that the client sent after its startup (the application_name
# of the startup message is NAME), and the TURNS: how many times the client sent bytes after the server had sent some since the client's last bytes (the round trips of the client, counted at the proxy).
use strict;
use warnings;
use IO::Socket::INET;
use IO::Select;
use Time::HiRes qw(time sleep);
$SIG{CHLD} = 'IGNORE';
$SIG{PIPE} = 'IGNORE';
my ($lport, $dport, $log, $delay) = @ARGV;
$delay = ($delay // 0) / 1000;
my $l = IO::Socket::INET->new(LocalAddr => '127.0.0.1', LocalPort => $lport, Listen => 50, ReuseAddr => 1) or die "listen: $!";
sub wr { my ($h, $b) = @_; while (length $b) { my $n = syswrite($h, $b); return 0 unless $n; substr($b, 0, $n) = '' } 1 }
while (my $c = $l->accept) {
  my $pid = fork;
  if ($pid) { close $c; next }
  my $s = IO::Socket::INET->new(PeerAddr => '127.0.0.1', PeerPort => $dport) or exit;
  binmode $_ for $c, $s;
  my ($app, $flush, $sync, $parse, $turns, $bytes) = ('-', 0, 0, 0, 0, 0);
  my ($buf, $started, $last) = ('', 0, '');
  my @q;    # [due, handle, data]
  my $sel = IO::Select->new($c, $s);
  my $done = 0;
  while (!$done) {
    my $wait = undef;
    if (@q) { my $d = $q[0][0] - time; $wait = $d > 0 ? $d : 0 }
    for my $h ($sel->can_read($wait)) {
      my $n = sysread($h, my $b, 65536);
      if (!$n) { $done = 1; last }
      if ($h == $c) {
        if (!$started) {
          # the startup message: length, protocol, key/value pairs
          $buf .= $b;
          if (length $buf >= 4) {
            my $len = unpack 'N', $buf;
            if (length $buf >= $len) {
              ($app) = substr($buf, 0, $len) =~ /application_name\0([^\0]*)\0/;
              $app //= '-';
              $buf = substr($buf, $len);
              $started = 1;
            }
          }
        } else {
          $turns++ if $last eq 's';
          $bytes += length $b;
          $buf .= $b;
          while (length $buf >= 5) {
            my ($t, $len) = unpack 'aN', $buf;
            last if length $buf < 1 + $len;
            $flush++ if $t eq 'H';
            $sync++ if $t eq 'S';
            $parse++ if $t eq 'P';
            substr($buf, 0, 1 + $len) = '';
          }
        }
        $last = 'c';
        push @q, [time + $delay, $s, $b];
      } else {
        $last = 's' if $started;
        push @q, [time + $delay, $c, $b];
      }
    }
    while (@q && $q[0][0] <= time) {
      my $e = shift @q;
      if (!wr($e->[1], $e->[2])) { $done = 1; last }
    }
  }
  if (open(my $f, '>>', $log)) {
    printf $f "app %s flush %d sync %d parse %d turns %d bytes %d\n", $app, $flush, $sync, $parse, $turns, $bytes;
    close $f;
  }
  exit;
}
