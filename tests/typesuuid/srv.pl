#!/usr/bin/perl
# srv.pl PORT: a scripted server for the uuid getter. The user name says what the one column of every result is: `U:W:OID`, a value W bytes wide (bytes (i*17+3) % 256)
# of the type OID, or NULL when W is 255. Every flight ends with a Sync and is answered by one result of one row: ParseComplete, BindComplete, ParameterDescription,
# RowDescription, DataRow, CommandComplete, ReadyForQuery.
use strict; use warnings; use IO::Socket::INET;
$SIG{CHLD} = 'IGNORE'; $SIG{PIPE} = 'IGNORE';
my $L = IO::Socket::INET->new(LocalAddr => '127.0.0.1', LocalPort => $ARGV[0], Listen => 64, ReuseAddr => 1) or die "listen $!";
sub m1 { my ($t, $b) = @_; $t . pack('N', length($b) + 4) . $b }
sub rdn { my ($s, $n) = @_; my $b = ''; while (length($b) < $n) { my $r = sysread($s, $b, $n - length($b), length $b); return undef unless $r } $b }
sub wr { my ($s, $d) = @_; my $o = 0; while ($o < length $d) { my $w = syswrite($s, $d, length($d) - $o, $o); return 0 unless defined $w; $o += $w } 1 }
while (1) {
  my $s = $L->accept or next;
  if (fork) { close $s; next }
  close $L; setsockopt($s, 6, 1, 1);
  my $h = rdn($s, 4) // exit; my $b = rdn($s, unpack('N', $h) - 4) // exit;
  my %p = split /\0/, substr($b, 4);
  my ($w, $oid) = $p{user} =~ /U:(\d+):(\d+)/ or exit;
  wr($s, m1('R', pack('N', 0)) . m1('S', "client_encoding\0UTF8\0") . m1('K', pack('NN', 1, 2)) . m1('Z', 'I'));
  my $val = $w == 255 ? pack('N', 0xffffffff) : pack('N', $w) . pack('C*', map { ($_ * 17 + 3) % 256 } 0 .. $w - 1);
  while (1) {
    while (1) { my $hd = rdn($s, 5) // exit; my ($t, $l) = unpack('aN', $hd); rdn($s, $l - 4) // exit if $l > 4; exit if $t eq 'X'; last if $t eq 'S' }
    my $d = m1('1', '') . m1('2', '') . m1('t', pack('n', 0))
      . m1('T', pack('n', 1) . "c\0" . pack('NnNnNn', 0, 0, $oid, 16, 0xffffffff, 0))
      . m1('D', pack('n', 1) . $val) . m1('C', "SELECT 1\0") . m1('Z', 'I');
    wr($s, $d) or exit;
  }
}
