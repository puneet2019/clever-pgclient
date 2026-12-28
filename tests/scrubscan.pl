#!/usr/bin/perl
# tests/scrubscan.pl PID PASSWORD VERIFIER [live]: reads the memory of the process PID, which is blocked in read(2) on its standard input, through /proc/PID/mem and counts, as raw bytes,
#   the password, the password with every byte xor 0x36 and xor 0x5c (the two blocks of HMAC's key), and the four keys of the SCRAM exchange that the verifier of the role
#   (SCRAM-SHA-256$iterations:salt$StoredKey:ServerKey) allows to compute: SaltedPassword, ClientKey, StoredKey, ServerKey;
# in two places: the dead part of the stack (from the lowest page of [stack] up to 256 bytes below the stack pointer that /proc/PID/syscall gives) and every other writable mapping
# (the heap, anonymous memory, the stacks of other tasks, data and bss; not [stack], [vvar], [vdso], [vsyscall], devices).
# Prints two lines: "dead-stack BYTES plain N ipad N opad N salted N client N stored N server N" and "other-memory BYTES ..." (the same counts).
# With `live` a third one, "live-stack BYTES ...": from 256 bytes below the stack pointer to the end of [stack], where the locals of the functions that still run are (a pool that main holds lies there).
# What it cannot see: registers, the 256 bytes at the stack pointer and the live part of the stack above (unless asked with `live`), memory that is not mapped writable, and a copy of a secret that is not
# these bytes (an encoding, a transformed or split value). Exit 2 when /proc cannot be read.
use strict;
use warnings;
no warnings 'portable';
use Digest::SHA qw(hmac_sha256 sha256);
use MIME::Base64 qw(decode_base64);
my ($pid, $pw, $ver, $live) = @ARGV;
my ($iter, $salt64, $stored64, $server64) = $ver =~ /^SCRAM-SHA-256\$(\d+):([^\$]+)\$([^:]+):(.+)$/ or die "verifier";
my $salt = decode_base64($salt64);
my $salted = my $u = hmac_sha256($salt . pack('N', 1), $pw);
for (2 .. $iter) { $u = hmac_sha256($u, $pw); $salted ^= $u; }
my $client = hmac_sha256("Client Key", $salted);
my $stored = decode_base64($stored64);
my $server = decode_base64($server64);
die "the stored key does not match the password" unless sha256($client) eq $stored;
my @names = qw(plain ipad opad salted client stored server);
my %pat = (plain => $pw, ipad => join('', map { chr(ord($_) ^ 0x36) } split //, $pw), opad => join('', map { chr(ord($_) ^ 0x5c) } split //, $pw),
  salted => $salted, client => $client, stored => $stored, server => $server);
open(my $m, '<', "/proc/$pid/maps") or do { print STDERR "cannot read /proc/$pid/maps: $!\n"; exit 2 };
my (@maps, $slo, $shi);
while (<$m>) {
  next unless /^([0-9a-f]+)-([0-9a-f]+) (\S+) \S+ \S+ \S+\s*(.*)$/;
  my ($lo, $hi, $perm, $name) = (hex($1), hex($2), $3, $4);
  if ($name eq '[stack]') { ($slo, $shi) = ($lo, $hi); next }
  next unless $perm =~ /^rw/;
  next if $name =~ /^\[(vvar|vdso|vsyscall|vvar_vclock)\]/ || $name =~ m{^/dev/};
  push @maps, [$lo, $hi];
}
close $m;
die "no [stack]" unless defined $shi;
open(my $sc, '<', "/proc/$pid/syscall") or do { print STDERR "cannot read /proc/$pid/syscall: $!\n"; exit 2 };
my @f = split ' ', (scalar <$sc> // '');
close $sc;
die "the process is not blocked in a system call" unless @f >= 9;
my $sp = hex($f[-2]);
die "the stack pointer is outside [stack]" unless $sp > $slo && $sp <= $shi;
open(my $mem, '<:raw', "/proc/$pid/mem") or do { print STDERR "cannot read /proc/$pid/mem: $!\n"; exit 2 };
sub scan {
  my ($from, $to) = @_;
  my %n = map { $_ => 0 } @names;
  my $read = 0;
  my $at = $from;
  my $keep = '';
  while ($at < $to) {
    my $want = $to - $at;
    $want = 1 << 20 if $want > 1 << 20;
    my $buf;
    my $got = sysseek($mem, $at, 0) ? sysread($mem, $buf, $want) : 0;
    if (!$got) { $at += 4096; $keep = ''; next; }
    $read += $got;
    my $s = $keep . $buf;
    for my $k (@names) {
      my $i = 0;
      while (($i = index($s, $pat{$k}, $i)) >= 0) { $n{$k}++ if $i + length($pat{$k}) > length($keep); $i++; }
    }
    $keep = substr($s, -31);
    $at += $got;
  }
  return ($read, map { $n{$_} } @names);
}
my $top = $sp - 256;
$top = $slo if $top < $slo;
my @d = scan($slo, $top);
my $oread = 0;
my %total = map { $_ => 0 } @names;
for my $r (@maps) {
  my ($read, @c) = scan($r->[0], $r->[1]);
  $oread += $read;
  $total{$names[$_]} += $c[$_] for 0 .. $#names;
}
my $line = sub { my ($what, $read, @c) = @_; join(' ', $what, $read, map { "$names[$_] $c[$_]" } 0 .. $#names) };
print $line->('dead-stack', @d), "\n";
print $line->('other-memory', $oread, map { $total{$_} } @names), "\n";
print $line->('live-stack', scan($top, $shi)), "\n" if ($live // '') eq 'live';
