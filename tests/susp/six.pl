# tests/susp/six.pl PORT: listens on [::1]:PORT only and answers the first message with an ErrorResponse, so that a client that gets here says so (a name with two addresses, 127.0.0.1 and ::1, of which only the second has a server)
use strict; use Socket qw(:all);
my $p = shift;
socket(my $l, PF_INET6, SOCK_STREAM, 0) or die "socket $!";
setsockopt($l, SOL_SOCKET, SO_REUSEADDR, 1);
bind($l, pack_sockaddr_in6($p, inet_pton(AF_INET6, '::1'))) or die "bind $!";
listen($l, 10) or die;
$SIG{PIPE} = 'IGNORE';
while (accept(my $c, $l)) {
  sysread($c, my $b, 4096);
  my $f = "SFATAL\0VFATAL\0C28000\0Mthis is the server on ::1\0\0";
  syswrite($c, 'E' . pack('N', 4 + length $f) . $f);
  close $c;
}
