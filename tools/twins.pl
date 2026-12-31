#!/usr/bin/perl
# tools/twins.pl: the suspended twins of the client's waiting calls.
#
#   tools/twins.pl --write FILE...     write the twins into the file of each original, after the marker line
#                                      (tests/twins.sh derives into a copy, formats it with clever fmt and compares: the files in src/ are formatted)
#   tools/twins.pl --program IN OUT    the same transformation on a test program: every function of IN that reaches a waiting call of the
#                                      client's public interface becomes a suspended function, and each such call outside a lambda becomes
#                                      its twin (IN imports pgclient or is a file of its package; the client's files, which hold the twins, follow OUT on the command line)
#   tools/twins.pl --list FILE...      print the functions that have a twin
#   tools/twins.pl --accept FILE...    write the digests of the originals whose twins are by hand (after the twins were looked at)
#
# The files are named on the command line: nothing is found by looking at a directory. A twin has the body of its original, in which each call of
# a waiting function is a call of its twin; it stands in the file of its original, with the visibility of its original (nothing becomes public or
# internal for it), after the marker line. The tool STOPS (exit 2, a line of the form `file:line: reason`) at anything it does not know:
#   - a call, by the name of a waiting function, whose receiver is not in the table RECV;
#   - a twin that would call a waiting function that has no twin (a template with a lambda, a series call, a function listed in NOTWIN);
#   - a twin whose text holds a primitive that blocks (net.wait, net.connect, connectTimeout, a sleep);
#   - a root or a hand-written twin that is missing from the files; a function defined twice;
#   - a function, other than a root or a hand-written suspended one, that holds a blocking primitive (`.wait(`, `.connect(`, `.connectTimeout(`, `.connectStart(`, a sleep): a helper that waits would be called by a twin;
#   - a call by the name of a waiting function on a receiver that the table types, when the type has no such function; a waiting call in the text of a string (`${..}`);
#   - a number of `fun` words that differs from the number of definitions found (an indented definition; the members of a locked class are left out);
#   - a locked class that names a capability or a wait of the runtime (its members have no twins);
#   - a public function that waits and is neither an entry nor in NOTWIN;
#   - an original whose twin is by hand and that is not what it was when the twin was last looked at (tools/twins.digest; tools/twins.pl --accept FILES after looking).
# The roots and take have their twins by hand (BYHAND), in the same files, above the marker. No comment is carried to a twin: a comment that stood above the original does not stand above the twin.
use strict;
use warnings;
use Digest::SHA;

my $MARK = "// ==== twins: derived by tools/twins.pl from the functions above; do not edit: tests/twins.sh derives them again and compares ====";

# the functions that wait by themselves: their twins are written by hand
my %ROOTS = map { $_ => 1 } ('Core.waitFor', 'Core.pumpOpen', 'cancelOn', 'Core.cancelsQuiet', 'poolWait');
# twins by hand: take, because the two say of themselves whether they hold a thread
my %BYHAND = map { $_ => 1 } ('PgPool.take');
# waiting functions that have no twin in this version (calls of a series, closures): a twin may not reach them
my %NOTWIN = map { $_ => 1 } ('Pg.batch', 'Pg.pipeline', 'Pg.script', 'Pg.each', 'Pg.transaction', 'Pg.nextResult', 'Pg.endResult', 'Pg.finish', 'pgWith', 'PgPool.use', 'PgPool.transaction');
# the interface the twins are made for: a twin is made of what these reach, nothing else
my @ENTRIES = ('pgConnect', 'Pg.query', 'Pg.next', 'Pg.skip', 'Pg.one', 'Pg.maybe', 'Pg.exec', 'Pg.commit', 'Pg.rollback',
  'Pg.copyFrom', 'Pg.put', 'Pg.copyRows', 'Pg.putRow', 'Pg.copyEnd', 'Pg.copyStop', 'Pg.copyTo', 'Pg.prepare', 'Pg.queryPrepared', 'Pg.learnTypes', 'Pg.listen', 'Pg.unlisten', 'Pg.notify', 'Pg.notification', 'PgCancel.cancel',
  'poolTake', 'PgPool.shut', 'PgPool.tend', 'PgPool.one', 'PgPool.maybe', 'PgPool.exec');
# receivers: the type of what stands left of the dot (`this` is the owner of the function)
my %RECV = ('this.core' => 'Core', 'core' => 'Core', 'db' => 'Pg', 'h' => 'PgCancel', 'c' => 'Core', 'z' => 'Core', 'pool' => 'PgPool');
# the pool's locked objects: their members never wait
$RECV{$_} = '-' for ('this.book', 'pool.book', 'pool.vault', 'pool.last', 'pool.numbers');
# receivers that are not of the client: the capabilities and the library's own values (a call on them is no call of a waiting function of ours)
for my $o (qw(net clock rng out err inp fs args io)) { $RECV{$o} = '-' }
my @BLOCKING = ('net.wait(', 'net.connect', 'connectTimeout(', '.sleepMs(', '.sleep(', 'clock.sleep');
# methods that bear the name of a waiting call and are told from it by the number of their arguments: `a.copyFrom(b)` of a slice and Pg.copyFrom(net, clock, sql), `vault.put(password)` and Pg.put(net, clock, bytes), `vault.copyTo(password, length)` and Pg.copyTo(net, clock, sql)
my %OTHER = ('copyFrom' => 1, 'put' => 1, 'copyTo' => 2);
my %KEYWORD = map { $_ => 1 } qw(if while for fun when return else val var match in until);

sub stop { my ($file, $line, $why) = @_; print STDERR "$file:$line: $why\n"; exit 2; }

sub slurp { my ($f) = @_; open(my $h, '<', $f) or die "$f: $!\n"; local $/; my $t = <$h>; close $h; return $t; }

# the text with strings and comments blanked (same length, newlines kept)
sub blank {
  my ($t) = @_;
  my $o = '';
  my $i = 0;
  my $n = length $t;
  while ($i < $n) {
    my $c = substr($t, $i, 1);
    if ($c eq '"') {
      my $j = $i + 1;
      while ($j < $n) {
        my $d = substr($t, $j, 1);
        if ($d eq '\\') { $j += 2; next }
        last if $d eq '"';
        $j++;
      }
      $j++ if $j < $n;
      my $s = substr($t, $i, $j - $i);
      $s =~ s/[^\n]/ /g;
      $o .= $s;
      $i = $j;
    } elsif ($c eq '/' && substr($t, $i, 2) eq '//') {
      my $j = index($t, "\n", $i);
      $j = $n if $j < 0;
      $o .= ' ' x ($j - $i);
      $i = $j;
    } else {
      $o .= $c;
      $i++;
    }
  }
  return $o;
}

# the end of the definition that begins at $i of the blanked text: the end of the balanced body, and of a body after `=` the end of its last line
sub def_end {
  my ($b, $i, $raw) = @_;
  my $n = length $b;
  my $depth = 0;
  my $k = $i;
  while ($k < $n) {
    my $c = substr($b, $k, 1);
    if ($c eq '(' || $c eq '{' || $c eq '[') { $depth++ }
    elsif ($c eq ')' || $c eq '}' || $c eq ']') { $depth-- }
    elsif ($c eq "\n" && $depth == 0) {
      # the next character is looked at in the text as it is: a comment line, blanked, would look like an indented line and become part of the definition
      my $nx = substr($raw, $k + 1, 1);
      return $k + 1 if $nx eq '' || $nx !~ /\s/ || $nx eq "\n";
    }
    $k++;
  }
  return $n;
}

my %fn;        # key => { file, owner, name, mods, start, end (offsets in the hand part), text, line, lam }
my %hand;      # file => the text above the marker
my @files;
our $MODE = "";
our $PIN = "";
# a definition; its type parameters (`fun <T> Row.list(..)`) and those of its owner (`fun <T> PgRange<T>.closed(..)`) are skipped
my $sig = qr/^((?:(?:private|internal|inline|partial|suspend|public)\s+)*)fun\s+(?:<[^()]*?>\s+)?(?:([A-Za-z_]\w*)(?:<[^()]*?>)?\.)?([A-Za-z_]\w*)\s*\(/m;

sub load_file {
  my ($f) = @_;
  my $t = slurp($f);
  my $p = index($t, $MARK);
  my $h = $p >= 0 ? substr($t, 0, $p) : $t;
  $h =~ s/\s+$//;
  $h .= "\n";
  $hand{$f} = $h;
  my $b = blank($h);
  while ($b =~ /$sig/g) {
    my ($mods, $owner, $name) = ($1, $2 // '', $3);
    my $start = $-[0];
    my $end = def_end($b, $start, $h);
    my $text = substr($h, $start, $end - $start);
    my $key = $owner ne '' ? "$owner.$name" : $name;
    my $line = 1 + (() = substr($h, 0, $start) =~ /\n/g);
    stop($f, $line, "$key is defined twice (also in $fn{$key}{file})") if $fn{$key};
    # the parameter list: from the first ( to its match
    my $btext = substr($b, $start, $end - $start);
    my $q = index($btext, '(');
    my $d = 0;
    my $r = $q;
    for (; $r < length $btext; $r++) {
      my $c = substr($btext, $r, 1);
      $d++ if $c eq '(';
      $d-- if $c eq ')';
      last if $d == 0;
    }
    my $params = substr($btext, $q, $r - $q + 1);
    $fn{$key} = { file => $f, owner => $owner, name => $name, mods => $mods, start => $start, end => $end, text => $text, line => $line,
      lam => ($params =~ /->/ ? 1 : 0), parlen => $r + 1, btext => $btext };
  }
  # every `fun` of the text is a definition that was found: an indented one, or one with a modifier that the pattern does not know, would stay unseen and its calls blocking
  if ($f ne $PIN) {
    my $words = () = $b =~ /\bfun\s/g;
    # the members of a locked class are indented; they have no twins, and need none as long as the class names no capability and no wait of the runtime
    while ($b =~ /^(?:(?:private|internal|public)\s+)*locked\s+class\s+(\w+)/mg) {
      my ($class, $at) = ($1, $-[0]);
      my $body = substr($b, $at, def_end($b, $at, $h) - $at);
      my $line = 1 + (() = substr($h, 0, $at) =~ /\n/g);
      stop($f, $line, "the locked class $class names $1: a member that could wait would have no twin") if $body =~ /\b(Net|Clock|Io|clvWait\w*)\b/;
      # a record or another name can hide the capability: the words of the blocking primitives need no types
      stop($f, $line, "the locked class $class holds the blocking primitive $1: a member that waits would hold the lock and its thread") if $body =~ /(\.(?:wait|connect|connectTimeout|connectStart|sleepMs|sleep))\s*\(/;
      $words -= () = $body =~ /\bfun\s/g;
    }
    my $found = scalar grep { $fn{$_}{file} eq $f } keys %fn;
    stop($f, 0, "the file has $words `fun` words and tools/twins.pl found $found definitions: a definition that is indented, or has a modifier that the tool does not know, would be passed over") if $words != $found;
  }
}

# the number of arguments of the call whose ( stands at $i of the blanked text
sub args_of {
  my ($b, $i) = @_;
  my ($d, $n, $any) = (0, 1, 0);
  for (my $k = $i; $k < length $b; $k++) {
    my $c = substr($b, $k, 1);
    if ($c =~ /[(\[{]/) { $d++ } elsif ($c =~ /[)\]}]/) { $d--; return $any ? $n : 0 if $d == 0 }
    elsif ($c eq ',' && $d == 1) { $n++ }
    $any = 1 if $k > $i && $c =~ /\S/;
  }
  return $any ? $n : 0;
}

# the calls of a function: [pos, recv ('' none), name, inlambda] over the blanked body (after the parameter list)
sub calls_of {
  my ($f) = @_;
  my $b = $f->{btext};
  my $body_from = $f->{parlen};
  # the regions of lambdas: `{ a, b ->` to the matching }
  my @lam;
  while ($b =~ /\{\s*(?:\w+\s*(?:,\s*\w+\s*)*)->/g) {
    my $s = $-[0];
    next if $s < $body_from;
    my $d = 0;
    my $e = $s;
    for (; $e < length $b; $e++) {
      my $c = substr($b, $e, 1);
      $d++ if $c eq '{';
      $d-- if $c eq '}';
      last if $d == 0;
    }
    push @lam, [$s, $e];
  }
  my @out;
  my $body = substr($b, $body_from);
  while ($body =~ /(\w+)\s*\(/g) {
    my $name = $1;
    my $pos = $-[1] + $body_from;
    next if $KEYWORD{$name};
    next if $OTHER{$name} && args_of($body, pos($body) - 1) == $OTHER{$name};
    my $before = $pos > 0 ? substr($b, 0, $pos) : '';
    my $recv = '';
    if ($before =~ /\.$/) {
      # a receiver: the dotted chain of names left of the dot, or an expression that ends in ) or ]
      if ($before =~ /((?:\w+\.)*\w+)\.$/) { $recv = $1 }
      else { $recv = '(expr)' }
    } elsif ($before =~ /\w$/) {
      next;    # part of a longer name (a generic or a type): not a call
    }
    my $in = 0;
    for my $l (@lam) { if ($pos > $l->[0] && $pos < $l->[1]) { $in = 1; last } }
    push @out, [$pos, $recv, $name, $in];
  }
  return @out;
}

die "usage: twins.pl --write FILE... | --accept FILE... | --program IN OUT FILE... | --list FILE... | --calls KEY FILE...\n" unless @ARGV >= 2;
my $mode = shift @ARGV;
my $callskey;
if ($mode eq '--calls') { $callskey = shift @ARGV }
our %WANT;
my ($pin, $pout, @libfiles);
if ($mode eq '--program') { ($pin, $pout) = splice(@ARGV, 0, 2) }
$MODE = $mode;
$PIN = $pin // "";
@files = @ARGV;
my $PUBFILE = "tools/twins.pub";

my %CAPTYPE = (net => "Net", clock => "Clock", rng => "Rng", out => "Out", err => "Out", inp => "In", fs => "Fs", args => "Args", io => "Io");
# does the function bind the name to something else than the capability that the table takes it for (a local `val`/`var` of that name, or a parameter of another type)?
sub rebinds {
  my ($f, $v) = @_;
  return 1 if substr($f->{btext}, $f->{parlen}) =~ /\b(?:val|var)\s+\Q$v\E\b/;
  my $head = substr($f->{btext}, 0, $f->{parlen});
  return $1 ne ($CAPTYPE{$v} // "") if $head =~ /\b\Q$v\E\s*:\s*&?\s*(?:mut\s+)?(\w+)/;
  return 0;
}

sub resolve {
  my ($f, $c) = @_;
  my ($pos, $recv, $name) = @$c;
  return $name if $recv eq "";
  my $type = $recv eq "this" ? $f->{owner} : $RECV{$recv};
  return undef unless defined $type;
  return undef if $type eq "-" && $recv =~ /^\w+$/ && rebinds($f, $recv);
  return "$type.$name";
}

sub analyse {
  load_file($_) for @files;
  my %names;      # the names of the functions that wait: filled below
  my %edge;
  my %waits = %ROOTS;
  for my $k (keys %BYHAND) { $waits{$k} = 1 }
  # edges by resolved key
  for my $k (sort keys %fn) {
    my @cs = calls_of($fn{$k});
    $fn{$k}{calls} = [@cs];
  }
  # waiting set: a function that calls a waiting function (a call in a lambda counts: the original waits then)
  for (;;) {
    my $more = 0;
    for my $k (sort keys %fn) {
      next if $waits{$k};
      for my $c (@{ $fn{$k}{calls} }) {
        my $t = resolve($fn{$k}, $c);
        next unless defined $t;
        if ($waits{$t}) { $waits{$k} = 1; $more = 1; last }
      }
    }
    last unless $more;
  }
  # templates and other functions that wait but are not twinned
  my %wnames = map { (split /\./, $_)[-1] => 1 } keys %waits;
  for my $k (sort keys %fn) {
    my $f = $fn{$k};
    next if $f->{name} =~ /Async$/ && $f->{mods} =~ /suspend/;
    for my $c (@{ $f->{calls} }) {
      my ($pos, $recv, $name) = @$c;
      next unless $wnames{$name};
      next if $recv eq '';
      next if defined resolve($f, $c);
      # the line of the call
      my $line = $f->{line} + (() = substr($f->{text}, 0, $pos) =~ /\n/g);
      stop($f->{file}, $line, "in $k: the call $recv.$name( has a receiver that tools/twins.pl does not know (add it to RECV, or write the call another way)");
    }
  }
  # a call by the name of a waiting function on a receiver whose type the table gives, but the type has no such function: the table is wrong for this variable (`var c = this.share()` is no Core)
  for my $k (sort keys %fn) {
    my $f = $fn{$k};
    next if $f->{name} =~ /Async$/ && $f->{mods} =~ /suspend/;
    for my $c (@{ $f->{calls} }) {
      my ($pos, $recv, $name) = @$c;
      next unless $wnames{$name} && $recv ne '';
      my $t = resolve($f, $c);
      next unless defined $t && $t !~ /^-\./ && !$fn{$t};
      my $line = $f->{line} + (() = substr($f->{text}, 0, $pos) =~ /\n/g);
      stop($f->{file}, $line, "in $k: the call $recv.$name( is taken for $t, and there is no such function: the receiver is not what tools/twins.pl takes it for");
    }
  }
  for my $k (sort keys %fn) {
    my $f = $fn{$k};
    my $handtwin = $f->{mods} =~ /suspend/;
    # a blocking primitive anywhere but in a root and in a hand-written suspended function: a helper that waits would be called by a twin, which would then hold its thread
    if (!$ROOTS{$k} && !$handtwin) {
      my $body = substr($f->{btext}, $f->{parlen});
      if ($body =~ /\.(?:wait|connect|connectTimeout|connectStart|sleepMs|sleep)\s*\(/) {
        my $at = $-[0];
        my $line = $f->{line} + (() = substr($f->{text}, 0, $f->{parlen} + $at) =~ /\n/g);
        stop($f->{file}, $line, "$k holds the blocking primitive $& and is not a root: a root has a twin written by hand (ROOTS), any other function must wait through a root");
      }
    }
    # a waiting call inside the text of a string (`${..}`): the text is blanked, so the call would stay blocking in the twin
    if ($handtwin) {
      # a hand-written suspended function must not call a blocking function that has a twin (it would hold its thread), and its `.wait(` is a look and not a wait: the time is 0u64
      for my $c (@{ $f->{calls} }) {
        next if $c->[3];
        my $t = resolve($f, $c);
        next unless defined $t && $waits{$t} && $fn{$t} && $fn{$t}{mods} !~ /suspend/;
        my $line = $f->{line} + (() = substr($f->{text}, 0, $c->[0]) =~ /\n/g);
        stop($f->{file}, $line, "$k is written by hand and suspended, and calls the blocking $t( : it would hold its thread (call its twin)");
      }
      my $hb = substr($f->{btext}, $f->{parlen});
      while ($hb =~ /\.wait\s*\(/g) {
        my $at = $+[0];
        my ($depth, @args, $cur) = (1);
        $cur = "";
        for (my $i = $at; $i < length $hb; $i++) {
          my $ch = substr($hb, $i, 1);
          if ($ch eq "(") { $depth++ }
          elsif ($ch eq ")") { $depth--; last if $depth == 0 }
          elsif ($ch eq "," && $depth == 1) { push @args, $cur; $cur = ""; next }
          $cur .= $ch;
        }
        push @args, $cur;
        my $third = $args[2] // "";
        $third =~ s/\s+//g;
        next if $third eq "0u64";
        my $line = $f->{line} + (() = substr($f->{text}, 0, $f->{parlen} + $at) =~ /\n/g);
        stop($f->{file}, $line, "$k is written by hand and suspended, and waits on a poller for a time that is not 0u64 ($third): that holds the thread; a wait of the runtime is clvWaitReadUntil");
      }
    }
    next if $handtwin;
    my $raw = $f->{text};
    while ($raw =~ /"((?:\\.|[^"\\])*)"/g) {
      my ($str, $off) = ($1, $-[1]);
      my $sp = 0;
      while (($sp = index($str, "\${", $sp)) >= 0) {
        # the text of `${..}` to its closing brace, inner braces counted
        my $bd = 0;
        my $se = $sp + 1;
        for (; $se < length $str; $se++) {
          my $ch = substr($str, $se, 1);
          $bd++ if $ch eq "{";
          $bd-- if $ch eq "}";
          last if $bd == 0;
        }
        my $inner = substr($str, $sp + 2, $se - $sp - 2);
        $sp = $se;
        while ($inner =~ /(\w+)\s*\(/g) {
          my $nm = $1;
          next unless $wnames{$nm};
          my $line = $f->{line} + (() = substr($raw, 0, $off) =~ /\n/g);
          stop($f->{file}, $line, "in $k: the waiting call $nm( stands in the text of a string: write it before the string");
        }
      }
    }
  }
  # a public function that waits and is neither an entry nor said to have no twin: it would have no twin, and nobody would be told
  my %listed = map { $_ => 1 } (@ENTRIES, keys %NOTWIN, keys %ROOTS, keys %BYHAND);
  for my $k (sort keys %waits) {
    my $f = $fn{$k} or next;
    next if $f->{mods} =~ /\b(?:private|internal|suspend)\b/;
    next unless $f->{owner} eq "" || $f->{owner} eq "Pg" || $f->{owner} eq "PgCancel" || $f->{owner} eq "PgPool";
    stop($f->{file}, $f->{line}, "$k is public and waits, and is neither an entry nor in NOTWIN of tools/twins.pl") unless $listed{$k};
  }
  check_digests();
  return %waits;
}

# the originals whose twins are written by hand: a change to one of them is not seen by the tool, so a digest of each is kept in tools/twins.digest, and a change stops the tool until a person has looked at the twin
sub decomment {
  my ($t) = @_;
  my $o = "";
  my $i = 0;
  my $n = length $t;
  while ($i < $n) {
    my $c = substr($t, $i, 1);
    if ($c eq "\"") {
      my $j = $i + 1;
      while ($j < $n) {
        my $d = substr($t, $j, 1);
        if ($d eq "\\") { $j += 2; next }
        last if $d eq "\"";
        $j++;
      }
      $j++ if $j < $n;
      $o .= substr($t, $i, $j - $i);
      $i = $j;
    } elsif ($c eq "/" && substr($t, $i, 2) eq "//") {
      my $j = index($t, "\n", $i);
      $j = $n if $j < 0;
      $i = $j;
    } else {
      $o .= $c;
      $i++;
    }
  }
  $o =~ s/\s+/ /g;
  return $o;
}

sub digest_of {
  my ($k) = @_;
  return Digest::SHA::sha256_hex(decomment($fn{$k}{text}));
}

sub digest_file {
  my $d = $0;
  $d =~ s{[^/]*$}{};
  return ($d eq "" ? "./" : $d) . "twins.digest";
}

sub check_digests {
  my %have;
  if (open(my $h, "<", digest_file())) {
    while (<$h>) { $have{$1} = $2 if /^(\S+) ([0-9a-f]{64})$/ }
    close $h;
  }
  for my $k (sort keys %ROOTS, sort keys %BYHAND) {
    my $f = $fn{$k} or next;
    my $tn = twin_name($f);
    next if defined $have{$k} && $have{$k} eq digest_of($k);
    my $tw = $fn{$tn};
    my $where = $tw ? "$tw->{file}:$tw->{line}" : "(missing)";
    stop($f->{file}, $f->{line}, "the original $k is not what it was when its hand-written twin $tn ($where) was last looked at: look at that twin, and when it still does what the original does, accept the change: tools/twins.pl --accept FILES (the digest is of the text without comments and with its white space made one: a call broken over lines counts as a change)");
  }
}

sub twin_name { my ($f) = @_; return $f->{owner} ne '' ? "$f->{owner}.$f->{name}Async" : "$f->{name}Async"; }

sub derive {
  my %waits = analyse();
  # reachable from the entries, through calls outside lambdas, among the waiting functions
  %WANT = ();
  my %want;
  my @todo;
  for my $e (@ENTRIES) {
    stop('tools/twins.pl', 0, "entry $e is not in the named files") unless $fn{$e};
    stop('tools/twins.pl', 0, "entry $e does not wait") unless $waits{$e};
    push @todo, $e;
  }
  while (@todo) {
    my $k = shift @todo;
    next if $want{$k};
    $want{$k} = 1;
    next if $ROOTS{$k} || $BYHAND{$k};
    my $f = $fn{$k};
    stop($f->{file}, $f->{line}, "$k has no twin in this version but is reached from an entry") if $NOTWIN{$k};
    stop($f->{file}, $f->{line}, "$k takes a lambda: it has no twin (write it by hand and name it in BYHAND)") if $f->{lam};
    for my $c (@{ $f->{calls} }) {
      my $t = resolve($f, $c);
      next unless defined $t && $waits{$t};
      my $line = $f->{line} + (() = substr($f->{text}, 0, $c->[0]) =~ /\n/g);
      if ($c->[3]) { stop($f->{file}, $line, "in $k: the waiting call $t( is inside a lambda: a lambda cannot suspend") }
      push @todo, $t;
    }
  }
  # the hand-written twins must exist
  for my $k (sort keys %want) {
    next unless $ROOTS{$k} || $BYHAND{$k};
    my $f = $fn{$k};
    my $tn = twin_name($f);
    stop($f->{file}, $f->{line}, "the hand-written twin $tn of $k is missing") unless $fn{$tn} && $fn{$tn}{mods} =~ /suspend/;
  }
  my %by;    # file => [twin texts in source order]
  for my $k (sort { $fn{$a}{file} cmp $fn{$b}{file} || $fn{$a}{start} <=> $fn{$b}{start} } keys %want) {
    next if $ROOTS{$k} || $BYHAND{$k};
    my $f = $fn{$k};
    my $t = $f->{text};
    my @cs = sort { $b->[0] <=> $a->[0] } grep { !$_->[3] } @{ $f->{calls} };
    for my $c (@cs) {
      my $tk = resolve($f, $c);
      next unless defined $tk && $waits{$tk};
      my $pos = $c->[0] + length $c->[2];
      substr($t, $pos, 0) = 'Async';
    }
    # the head
    my $mods = $f->{mods};
    $mods =~ s/\b(partial|inline)\s+//g;
    $mods =~ s/\s+$//;
    my $head = ($mods ne '' ? "$mods " : '') . 'suspend fun ';
    my $name = $f->{name};
    $t =~ s/^(?:(?:private|internal|inline|partial|suspend|public)\s+)*fun\s+((?:[A-Za-z_]\w*\.)?)\Q$name\E\s*\(/$head$1${name}Async(/;
    for my $p (@BLOCKING) {
      my $at = index(blank($t), $p);
      if ($at >= 0) {
        my $line = $f->{line} + (() = substr($t, 0, $at) =~ /\n/g);
        stop($f->{file}, $line, "the twin of $k holds the blocking primitive $p");
      }
    }
    push @{ $by{ $f->{file} } }, $t;
  }
  %WANT = %want;
  return %by;
}

sub render {
  my ($file, $texts) = @_;
  my $h = $hand{$file};
  return $h unless $texts && @$texts;
  my @t = map { my $x = $_; $x =~ s/\s+$//; $x . "\n" } @$texts;
  return $h . "\n" . $MARK . "\n\n" . join("\n", @t);
}

if ($mode eq "--accept") {
  load_file($_) for @files;
  for my $f (values %fn) { $f->{calls} = [calls_of($f)] }
  open(my $o, ">", digest_file()) or die "digest file: $!\n";
  print $o "# tools/twins.pl: a digest of each original whose twin is written by hand (tools/twins.pl --accept FILES rewrites it after the twin has been looked at)\n";
  for my $k (sort keys %ROOTS, sort keys %BYHAND) { die "no $k in the files\n" unless $fn{$k}; print $o "$k ", digest_of($k), "\n" }
  close $o;
  print "accepted: ", scalar(keys %ROOTS) + scalar(keys %BYHAND), " digests\n";
  exit 0;
}

if ($mode eq "--calls") {
  my %waits = analyse();
  my $f = $fn{$callskey} or die "no $callskey\n";
  print "$callskey waits: ", ($waits{$callskey} ? 'yes' : 'no'), "\n";
  for my $c (@{ $f->{calls} }) {
    my $t = resolve($f, $c);
    print "  $c->[1] . $c->[2]  -> ", (defined $t ? $t : '?'), ($t && $waits{$t} ? '  WAITS' : ''), ($c->[3] ? '  (lambda)' : ''), "\n";
  }
  exit 0;
}

if ($mode eq "--write" || $mode eq "--list") {
  my %by = derive();
  my $bad = 0;
  my @pub;
  for my $file (@files) {
    my $want = render($file, $by{$file});
    if ($mode eq '--write') {
      open(my $o, '>', $file) or die "$file: $!\n";
      print $o $want;
      close $o;
    }
  }
  # the public twins, for the program mode: Type.name or name of every twin whose original is not private/internal
  for my $k (sort keys %fn) {
    my $f = $fn{$k};
    next unless $by{ $f->{file} };
    my $tn = twin_name($f);
    # a twin that was made: its original is reached and not by hand; the visibility of the original
    push @pub, $k if $f->{mods} !~ /\b(private|internal)\b/ && grep { index($_, " ${\ ($f->{owner} ne '' ? $f->{owner} . '.' : '')}$f->{name}Async(") >= 0 } @{ $by{ $f->{file} } };
  }
  my $n = 0;
  $n += scalar @{ $by{$_} } for keys %by;
  if ($mode eq '--list') { print "$_\n" for @pub; exit 0 }
  print "twins: $n functions in ", scalar(keys %by), " files\n";
  exit($bad ? 1 : 0);
}

if ($mode eq '--program') {
  derive();
  # the library's waiting functions that have a twin: "Type.name" or "name"
  my %lib;
  for my $k (keys %WANT, keys %ROOTS, keys %BYHAND) { $lib{ $k =~ /\./ ? $k : "LIB:$k" } = 1 }
  %fn = ();
  %hand = ();
  @files = ($pin);
  load_file($pin);
  my $f0 = $fn{ (sort keys %fn)[0] // '' };
  my $text = $hand{$pin};
  my $B = blank($text);
  # the types of the variables of a function: from its parameters, from `val`/`var` with a type or with an initializer that names the type
  my %ret;    # function name => its declared return type
  for my $k (keys %fn) {
    my $f = $fn{$k};
    my $pl = substr($f->{btext}, 0, $f->{parlen});
    my $rest = substr($f->{btext}, $f->{parlen});
    if ($rest =~ /^\s*:\s*&?(?:mut\s+)?(\w+)/) { $ret{$f->{name}} = $1 }
  }
  my %ptype;
  my %names = map { (split /\./, ($_ =~ s/^LIB://r))[-1] => 1 } grep { $_ !~ /^(?:Core|Row|Cache|Series)\./ } keys %lib;
  my %localwait;
  for my $k (keys %fn) {
    my $f = $fn{$k};
    my $pl = substr($f->{btext}, 0, $f->{parlen});
    my %env;
    $pl =~ s/^[^(]*\(//;
    $pl =~ s/\)\s*$//;
    my $depth = 0;
    my $cur = '';
    my @parts;
    for my $ch (split //, $pl) {
      $depth++ if $ch =~ /[(<\[]/;
      $depth-- if $ch =~ /[)>\]]/;
      if ($ch eq ',' && $depth == 0) { push @parts, $cur; $cur = ''; next }
      $cur .= $ch;
    }
    push @parts, $cur if $cur =~ /\S/;
    for my $p (@parts) { if ($p =~ /(\w+)\s*:\s*&?\s*(?:mut\s+)?(\w+)/) { $env{$1} = $2 } }
    my $body = substr($f->{btext}, $f->{parlen});
    while ($body =~ /\b(?:val|var)\s+(\w+)\s*(?::\s*&?\s*(?:mut\s+)?(\w+))?[ \t]*=[ \t]*(?:\n[ \t]*(?=pgConnect\())?([^\n]*)/g) {   # the formatter breaks a long line behind the `=`; only this call is looked for there, for a string is blanked here and looks the same
      my ($v, $ty, $init) = ($1, $2, $3);
      print STDERR "  decl $k: $v ty=", $ty // "-", " init=$init\n" if $ENV{TWINS_DEBUG} && $k eq "bad";
      if (!defined $ty) {
        if ($init =~ /^pgConnect\(/) { $ty = 'Pg' }
        elsif ($init =~ /^(\w+)\.share\(\)/ && $env{$1}) { $ty = $env{$1} }
        elsif ($init =~ /^(\w+)\.canceller\(\)/) { $ty = 'PgCancel' }
        elsif ($init =~ /^(\w+)\(/ && $ret{$1}) { $ty = $ret{$1} }
        elsif ($init =~ /^(\w+)\s*\{/ && $ret{$1}) { $ty = $ret{$1} }
        elsif ($init =~ /^([A-Z]\w*)\(/) { $ty = $1 }
        elsif ($init =~ /^(\w+)\.(?:share|take)\(\)/) { $ty = $env{$1} // '?' }
        else { $ty = '?' }
      }
      next if $ty eq "?" && defined $env{$v};
      $env{$v} = $ty;
    }
    $f->{env} = {%env};
    print STDERR "env $k: ", join(" ", map { "$_=$env{$_}" } sort keys %env), "\n" if $ENV{TWINS_DEBUG};
  }
  # the receivers of a call, by the environment of its function; a call in a lambda is blocking and is left as it is
  sub prog_resolve {
    my ($f, $c, $lib, $names) = @_;
    my ($pos, $recv, $name, $in) = @$c;
    if ($recv eq '') {
      return $name if $fn{$name};
      return "LIB:$name" if $lib->{"LIB:$name"};
      return undef;
    }
    my $ty = $recv eq "this" ? $f->{owner} : $f->{env}{$recv};
    $ty = undef if defined $ty && $ty eq "";
    undef $ty if defined $ty && $ty eq "?";
    if (!defined $ty) {
      if ($names->{$name} && $recv !~ /^(?:net|clock|rng|out|err|inp|fs|args|io)$/) {
        return "?$recv.$name";
      }
      return undef;
    }
    return "$ty.$name";
  }
  my %pw = ();
  for my $k (keys %fn) { $fn{$k}{pc} = [ map { my $t = prog_resolve($fn{$k}, $_, \%lib, \%names); [$_, $t] } calls_of($fn{$k}) ] }
  # an unknown receiver of a call that has the name of a waiting function: stop
  for my $k (sort keys %fn) {
    my $f = $fn{$k};
    for my $x (@{ $f->{pc} }) {
      my ($c, $t) = @$x;
      next unless defined $t && $t =~ /^\?/;
      next if $c->[3];
      # a waiting call is given net and clock: without an argument it is another function of that name (poolOptions(..).learnTypes())
      next if substr($f->{text}, $c->[0]) =~ /\b\Q$c->[2]\E\(\s*(\))?/ && defined $1;
      my $line = $f->{line} + (() = substr($f->{text}, 0, $c->[0]) =~ /\n/g);
      stop($pin, $line, "in $k: the receiver of $c->[1].$c->[2]( is not a variable whose type the tool can tell (a Pg, a PgCancel or a type of the file): write it as one");
    }
  }
  # the waiting functions of the program
  my %pwait;
  for (;;) {
    my $more = 0;
    for my $k (sort keys %fn) {
      next if $pwait{$k};
      for my $x (@{ $fn{$k}{pc} }) {
        my ($c, $t) = @$x;
        next unless defined $t;
        next if $c->[3] && 0;
        if ($lib{$t} || $pwait{$t}) { $pwait{$k} = 1; $more = 1; last }
      }
    }
    last unless $more;
  }
  my @twins;
  my @cut;
  # a function that is suspended already, and main, are replaced by their suspended form under the same name; every other one has a twin NameAsync
  my %inlam;
  for my $k (keys %fn) { for my $x (@{ $fn{$k}{pc} }) { $inlam{ $x->[1] } = 1 if defined $x->[1] && $x->[0]->[3] } }
  # in place: main, a function that is suspended already, and every function that no lambda calls (a lambda runs blocking, and needs the blocking original)
  my %inplace = map { $_ => 1 } grep { $_ eq "main" || $fn{$_}{mods} =~ /\bsuspend\b/ || !$inlam{$_} } keys %fn;
  for my $k (sort { $fn{$a}{start} <=> $fn{$b}{start} } keys %pwait) {
    my $f = $fn{$k};
    stop($pin, $f->{line}, "$k takes a lambda: no twin") if $f->{lam};
    my $t = $f->{text};
    my @cs = sort { $b->[0]->[0] <=> $a->[0]->[0] } grep { !$_->[0]->[3] && defined $_->[1] && ($lib{ $_->[1] } || $pwait{ $_->[1] }) } @{ $f->{pc} };
    for my $x (@cs) {
      my $c = $x->[0];
      substr($t, $c->[0] + length $c->[2], 0) = "Async" unless $inplace{ $x->[1] };
    }
    my $mods = $f->{mods};
    $mods =~ s/\b(partial|inline|suspend)\s+//g;
    $mods =~ s/\s+$//;
    my $head = ($mods ne "" ? "$mods " : "") . "suspend fun ";
    my $name = $f->{name};
    my $newname = $inplace{$k} ? $name : "${name}Async";
    push @cut, [$f->{start}, $f->{end}] if $inplace{$k};
    $t =~ s/^(?:(?:private|internal|inline|partial|suspend|public)\s+)*fun\s+((?:[A-Za-z_]\w*\.)?)\Q$name\E\s*\(/$head$1$newname(/;
    # the annotations above the original (@limits ..) go with the twin
    my $above = substr($text, 0, $f->{start});
    my $ann = '';
    while ($above =~ /((?:^@[^\n]*\n)+)\z/m) { $ann = $1 . $ann; $above = substr($above, 0, $-[1]) }
    push @twins, $ann . $t;
  }
  if (!$pwait{'main'}) {
    # a program that does not wait (a scripted server, a helper): it runs as it is
    open(my $o, '>', $pout) or die "$pout: $!\n";
    print $o $text;
    close $o;
    print "program: nothing waits, copied\n";
    exit 0;
  }
  # the file: the original without its main (and the annotation above it), then the twins
  my $out = $text;
  for my $r (sort { $b->[0] <=> $a->[0] } @cut) {
    my $head = substr($out, 0, $r->[0]);
    $head =~ s/((?:^@[^\n]*\n)+)\z//m;
    $out = $head . substr($out, $r->[1]);
  }
  $out =~ s/\s+$//;
  open(my $o, '>', $pout) or die "$pout: $!\n";
  print $o $out, "\n\n// ---- the same, suspended: made by tools/twins.pl --program from the functions above (main is the suspended one) ----\n\n", join("\n", map { s/\s+$//r . "\n" } @twins);
  close $o;
  print "program: ", scalar(@twins), " suspended functions\n";
  exit 0;
}

die "unknown mode $mode\n";
