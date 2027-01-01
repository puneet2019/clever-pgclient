#!/usr/bin/env perl
# One Lean at a time, for `clever gate` and `clever prove` with little memory.
#   CLEVER_LEAN=$(perl tools/onelean.pl DIR) clever gate ..
# CleverLang 0.5.0 compiles the Lean model of a program and, at the same time, the same model without its proofs, which the
# audit compares with it. Each takes gigabytes for a program of this size. With this between them the second waits for the
# first. What is run, its arguments, its output and its exit code are the same: this takes a lock and becomes the real Lean.
#
# Called with DIR it makes DIR/bin/lean (a link to this file) and DIR/lib (a link to the real Lean's own library, which
# Lean and the audit look for beside bin) and prints the path for CLEVER_LEAN. The real Lean is the one CLEVER_LEAN names,
# else the one of ../lean-toolchain in elan's toolchains, where `clever` finds it too.
use strict;
use warnings;
use Cwd qw(abs_path);
use Fcntl qw(:flock);
use File::Basename qw(dirname);
use File::Path qw(make_path);

sub quit { print STDERR "onelean: $_[0]\n"; exit 127 }

if ($0 =~ m{^(.*)/bin/lean$}) {
  my $dir = $1;
  my $lib = readlink "$dir/lib" or quit("$dir/lib is no link: $!");
  my $real = dirname($lib) . '/bin/lean';
  if (grep { $_ eq '-o' } @ARGV) {
    $^F = 1023; # the file stays open over exec, and the lock with it, until that process has ended, however it ends
    open my $lock, '>', "$dir/lock" or quit("$dir/lock: $!");
    flock $lock, LOCK_EX or quit("$dir/lock: $!");
    exec { $real } $real, @ARGV or quit("$real: $!");
  }
  exec { $real } $real, @ARGV or quit("$real: $!");
}

@ARGV == 1 or quit('usage: CLEVER_LEAN=$(perl tools/onelean.pl DIR)');
my $me = abs_path($0);
-x $me or quit("$me is not executable: chmod +x it");
my $real = $ENV{CLEVER_LEAN};
if (!$real) {
  my $pin = dirname(dirname($me)) . '/lean-toolchain';
  open my $h, '<', $pin or quit("$pin: $!");
  my $name = <$h> // '';
  $name =~ s/\s+\z//;
  $name =~ s{/}{--}g;
  $name =~ s{:}{---}g;
  $real = ($ENV{ELAN_HOME} || "$ENV{HOME}/.elan") . "/toolchains/$name/bin/lean";
}
-x $real or quit("no Lean at $real: set CLEVER_LEAN to it");
$real = abs_path($real);
$real ne $me or quit('CLEVER_LEAN names a directory of onelean already');
my $lib = dirname(dirname($real)) . '/lib';
$real =~ m{/bin/lean$} && -d $lib or quit("$real is not DIR/bin/lean with its DIR/lib");
make_path("$ARGV[0]/bin");
my $dir = abs_path($ARGV[0]) or quit("$ARGV[0]: $!");
for (['bin/lean', $me], ['lib', $lib]) {
  my ($name, $to) = @$_;
  next if (readlink "$dir/$name" // '') eq $to;
  # put in place at once, so that two calls for the same DIR do not disturb each other
  symlink $to, "$dir/$name.$$" and rename "$dir/$name.$$", "$dir/$name" or quit("$dir/$name: $!");
}
print "$dir/bin/lean\n";
