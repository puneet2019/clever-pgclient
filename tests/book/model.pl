#!/usr/bin/perl
# tests/book/model.pl SERVE SEED SECONDS [skipring]: random worlds against the book behind tests/book/serve.clvr, every answer and every ring compared with a model that was written apart from the book, from its rules in words (who asks
# first is served first, at most `most` connections and two logins, a pause after a failed login ...), with lists of tasks and not with the book's fields. It never sees the book's inside. A task here does only what a caller may do, and it
# looks only when it is awake: at once after it sat down, when its bell was rung, or when `until` has come. So a wake that the book forgets is a task that sleeps although the model says that something is his. skipring: one ring in ten does
# not arrive; the model must find that (the control of tests/book.sh).
use strict; use IO::Socket::INET; use Time::HiRes qw(time);
my ($bin, $seed, $secs, $fault) = @ARGV; $fault //= '';
srand($seed);
my $l = IO::Socket::INET->new(LocalAddr => '127.0.0.1', LocalPort => 0, Listen => 1) or die;
my $pid = fork; if (!$pid) { $ENV{MPORT} = $l->sockport; exec $bin or die }
my $s = $l->accept; binmode $s; setsockopt($s, 6, 1, 1);
my ($HAVE, $OPENS, $WAIT, $LATE, $FULL, $CROWD, $AWAY, $REFUSED, $CLOSED, $GONE, $BELL, $DONE) = (1 .. 12);
my ($MINE, $KEPT, $GCLOSED, $FOREIGN, $GGONE, $COPY) = (0 .. 5);
my @nm = ('0', qw(HAVE OPENS WAIT LATE FULL CROWD AWAY REFUSED CLOSED GONE BELL DONE));
my $steps = 0; my $worlds = 0; my %count; my @hist; my $overtaken = 0;
sub call {
  my @w = @_; push @w, 0 while @w < 10;
  syswrite($s, pack('Q<10', @w)) == 80 or die "send";
  my $b = ''; while (length $b < 64) { sysread($s, $b, 64 - length $b, length $b) or do { print "WRONG the book ended (a trap) after: @hist[-5..-1]\n"; exit 1 } }
  my ($k, @to) = unpack('Q<8', $b); $steps++;
  push @hist, "[@w[0..8] -> $k: @to]"; shift @hist if @hist > 14;
  return ($k, @to);
}
my ($now, $most, $line, $blocks, $closed, $pause, $refused, $fails, $id, $lastturn, %out, @idle, @wait, %used, $timeouts, %bellused, $ringing, %leases, @old, $bells);
# a task: { turn dl blocks st: line|given|has|opens  seat slot ticket awake until bell }
my %task; my $tn;
sub bad { my ($what) = @_; print "WRONG seed $seed world $worlds step $steps: $what\n   ", join("\n   ", @hist), "\n"; kill 9, $pid; exit 1 }
sub used { return scalar(@idle) + scalar(grep { defined $_->{slot} } values %task) }
sub opening { return scalar(grep { $_->{st} eq 'opens' || $_->{st} eq 'givenopen' } values %task) }
sub mayopen { return !$closed && $now >= $pause && used() < $most && opening() < 2 }
sub first { my @l = sort { $a->{turn} <=> $b->{turn} } grep { $_->{st} eq 'line' } values %task; return @l }
sub vain { my ($dl) = @_; return used() == 0 && $now < $pause && ($refused || $pause >= $dl) }
sub freeslot { my ($sl, $why) = @_; bad("$why: slot $sl is over the maximum $most") if $sl >= $most; for my $t (values %task) { bad("$why: slot $sl belongs to turn $t->{turn} too") if defined $t->{slot} && $t->{slot} !~ m{[?]} && $t->{slot} == $sl } bad("$why: slot $sl is idle too") if grep { $_ == $sl } @idle }
my %ticket;
sub newticket { my ($k) = @_; bad("ticket $k was used before") if $ticket{$k}++; }
# after every step: who gets what, as the notes say it. The first in line has a claim to a place for a login; what the book gave away without an answer (a seat that has a slot) is known from the rules
sub settle {
  my ($why, $ring) = @_;
  # the first in line gets the free place now (one for each step)
  my @l = first();
  if (@l && mayopen()) { my $t = $l[0]; $t->{st} = 'givenopen'; $t->{slot} = "?$t->{turn}"; $t->{news} = 1 }
  if ($ring) {
    my ($t) = grep { ($_->{bell} // 0) == $ring && ($_->{st} eq 'line' || $_->{st} eq 'given' || $_->{st} eq 'givenopen') } values %task;
    bad("$why: a bell is rung that belongs to nobody who waits: $ring") unless $t;
    $ringing++;
    $count{ring}++;
    if ($fault eq 'skipring' && rand() < 0.1) { call(9); $ringing--; return }
    $t->{awake} = 1;
    # a ringer can be slow to say so
    if (rand() < 0.8) { call(9); $ringing-- }
  }
}
# nobody who can go on sleeps: whoever has something given to him, and the first in line when there is something for him, is awake or wakes in time. `made` allows one step of a chain: a task that is awake and has
# news will call the next one when he looks
sub alive {
  my @t = values %task;
  my $sleeps = sub { my ($t, $by) = @_; return 0 if !$t->{bell} && $t->{until} <= $now + 5_000_000; return !$t->{awake} && !($t->{until} <= $by) };
  for my $t (@t) { bad("turn $t->{turn} has something (" . $t->{st} . ") and sleeps till $t->{until}, now $now") if ($t->{st} eq 'given' || $t->{st} eq 'givenopen') && $sleeps->($t, $now) && $t->{bell} }
  return if grep { $_->{st} eq 'given' || $_->{st} eq 'givenopen' } @t;
  my @l = first(); return unless @l; my $f = $l[0];
  bad("a connection is idle and turn $f->{turn} waits") if @idle;
  bad("the pool is shut and the first in line sleeps, turn $f->{turn}") if $closed && $sleeps->($f, $now);
  bad("the first in line waits in vain and sleeps, turn $f->{turn}, till $f->{until}, pause $pause") if vain($f->{dl}) && $sleeps->($f, $now);
  bad("a place is free at $pause and the first in line sleeps till $f->{until}, turn $f->{turn}") if !$closed && used() < $most && opening() < 2 && $f->{dl} > $pause && $sleeps->($f, $pause > $now ? $pause : $now);
}
sub figures {
  my ($k, @f) = call(8, $now);
  my $o = opening(); my $u = used();
  my @want = ($u - $o, scalar(@idle), $u - $o - scalar(@idle), scalar(first()), $timeouts, $f[5], $o);
  for my $i (0 .. 6) { bad("figure $i is $f[$i], due $want[$i]") if $f[$i] != $want[$i] }
}
# the answer to a task that has no seat, or that looks. $new: he asks for the first time
sub expect {
  my ($t, $new) = @_;
  my @l = grep { $_ != $t } first();
  my $ahead = grep { $_->{turn} < $t->{turn} } @l;
  return $CLOSED if $closed;
  return $HAVE if $new && !$ahead && @idle;
  return $LATE if $now >= $t->{dl};
  return $HAVE if !$ahead && @idle;
  return $OPENS if !$ahead && mayopen();
  return $refused ? $REFUSED : $AWAY if vain($t->{dl});
  return $WAIT unless $new;
  return $FULL if @l >= $line;
  return $CROWD if $t->{blocks} && (grep { $_->{blocks} } @l) >= $blocks;
  return $WAIT;
}
sub sit { my ($t, $seat) = @_; for my $o (values %task) { bad("seat $seat has two") if defined $o->{seat} && $o->{seat} == $seat && $o != $t } $t->{st} = 'line'; $t->{seat} = $seat; $t->{slot} = undef; $t->{awake} = 1; $t->{until} = $now; $t->{bell} = $bellused{$seat} // 0;
  if (!$t->{bell} && $bells && rand() < $bells) { my $h = $seat + 1000; my ($k) = call(11, $seat, $t->{turn}); bad("seat $seat has a bell already: $k") if $k; ($k) = call(2, $seat, $t->{turn}, $h); bad("the bell of seat $seat is not taken: $k") if $k != $WAIT; $bellused{$seat} = $h; $t->{bell} = $h } }
sub gone { my ($t) = @_; delete $task{$t->{turn}} }
# the answer k with the words has come for task t
sub answer {
  my ($t, $k, $want, $why, @to) = @_;
  bad("$why: the answer to turn $t->{turn} is $nm[$k], due $nm[$want]") if $k != $want;
  bad("$why: the turn is $to[2], due $t->{turn}") if $k != $GONE && $to[2] != $t->{turn} && $why ne 'look';
  $count{"$why $nm[$k]"}++;
  if ($k == $HAVE) { my $sl = pop @idle; bad("$why: slot $to[0], due the one given back last, $sl") if $to[0] != $sl; freeslot($sl, $why); newticket($to[1]); $t->{slot} = $sl; $t->{ticket} = $to[1]; $t->{st} = 'has'; $t->{seat} = undef }
  elsif ($k == $OPENS) { freeslot($to[0], $why); newticket($to[1]); $t->{slot} = $to[0]; $t->{ticket} = $to[1]; $t->{st} = 'opens'; $t->{seat} = undef }
  elsif ($k == $WAIT) { sit($t, $to[0]) if !defined $t->{seat} }
  else { $timeouts++ if $k == $LATE; gone($t) }
  # an ask changes nothing for those who wait: when a pause has just ended the first of them wakes by himself
  if ($why eq "ask") { bad("an ask rings") if $to[3]; return }
  settle($why, $to[3]);
}
sub ask {
  my $dl = rand() < 0.3 ? 1e18 : $now + int(rand(300)) * 1_000_000; $dl = $now if rand() < 0.02;
  my $t = { turn => $lastturn + 1, dl => $dl, blocks => rand() < 0.4 ? 1 : 0, st => 'new', awake => 1, until => $now };
  $lastturn++;
  my $want = expect($t, 1);
  my ($k, @to) = call(1, $now, $dl, $t->{blocks});
  $task{$t->{turn}} = $t if $k == $HAVE || $k == $OPENS || $k == $WAIT;
  answer($t, $k, $want, 'ask', @to);
}
sub look {
  my ($t) = @_;
  $t->{awake} = 0;
  my $want; my $st = $t->{st};
  my $seat = $t->{seat};
  if ($st eq 'given') { $want = $HAVE } elsif ($st eq 'givenopen') { $want = $closed ? $CLOSED : $now < $t->{dl} ? $OPENS : $LATE } else { $want = expect($t, 0) }
  # a turn that does not sit there changes nothing
  if (rand() < 0.1) { my ($k) = call(3, $seat, $t->{turn} + (rand() < 0.5 ? 1 : -1), $now); bad("a wrong turn looks: $nm[$k]") if $k != $GONE }
  my ($k, @to) = call(3, $seat, $t->{turn}, $now);
  bad("look: the answer to turn $t->{turn} ($st) is $nm[$k], due $nm[$want]") if $k != $want;
  $count{"look $st $nm[$k]"}++;
  if ($st eq 'line') {
    if ($k == $WAIT) { $t->{until} = $to[4]; my $long = $t->{bell} ? $t->{dl} : ($now + 5_000_000); bad("he sleeps to $to[4], past $long") if $to[4] > $long && $to[4] > $t->{dl}; bad("no bell and he sleeps longer than 5 ms") if !$t->{bell} && $to[4] > $now + 5_000_000; bad("a wait that is over: $to[4] at $now") if $to[4] <= $now; bad("a ring with B_WAIT") if $to[3]; return }
    $t->{seat} = undef; return answer($t, $k, $want, 'look', @to);
  }
  $t->{seat} = undef;
  if ($st eq 'given') { bad("he is given slot $to[0], due $t->{slot}") if $to[0] != $t->{slot}; newticket($to[1]); $t->{ticket} = $to[1]; $t->{st} = 'has' }
  elsif ($k == $OPENS) { $t->{slot} = undef; freeslot($to[0], 'look'); newticket($to[1]); $t->{slot} = $to[0]; $t->{ticket} = $to[1]; $t->{st} = 'opens' }
  else { $timeouts++ if $k == $LATE; gone($t) }
  settle('look', $to[3]);
}
sub give {
  my ($t, $rests) = @_;
  # what is not his changes nothing
  if (rand() < 0.3) { for my $x ([$id + 1, $t->{ticket}, 1, $FOREIGN], [0, $t->{ticket}, 1, $FOREIGN], [$id, $t->{ticket}, 0, $COPY], [$id, $t->{ticket} + 1000000, 1, $GGONE], @old ? [$id, $old[rand @old][1], 1, $GGONE] : ()) { my ($k, @to) = call(6, $x->[0], $t->{slot}, $x->[1], $x->[2], int(rand(2)), $now); bad("a wrong give is answered $k, due $x->[3]") if $k != $x->[3]; bad("a wrong give rings") if $to[3]; my ($q) = call(10, $x->[0], $t->{slot}, $x->[1], $x->[2]); bad("whose: $q") if $q != $x->[3] } figures(); }
  my ($sl, $tk) = ($t->{slot}, $t->{ticket});
  my ($k, @to) = call(6, $id, $sl, $tk, 1, $rests, $now);
  push @old, [$sl, $tk]; shift @old if @old > 50;
  gone($t);
  if (!$rests || $closed) { bad("give: $k, due G_CLOSED") if $k != $GCLOSED; $count{'give closed'}++ }
  else {
    bad("give: $k, due G_KEPT") if $k != $KEPT;
    my @l = first();
    if (@l) { my $f = $l[0]; $f->{st} = 'given'; $f->{slot} = $sl; $count{'give handed'}++ } else { push @idle, $sl; $count{'give idle'}++ }
  }
  # a handed one leaves no place free, but settle must not give a place in the same step when the rule says that one step rings one bell
  if ($k == $KEPT) { my $r = $to[3]; if ($r) { my ($f) = grep { defined $_->{seat} && ($_->{bell} // 0) == $r } values %task; bad("give rings a bell that is not the first one's") unless $f && $f->{st} eq 'given'; $f->{awake} = 1; $ringing++; $count{ring}++; if ($fault eq 'skipring' && rand() < 0.1) { $f->{awake} = 0 } if (rand() < 0.8) { call(9); $ringing-- } } }
  else { settle('give', $to[3]) }
  my ($k2, @t2) = call(6, $id, $sl, $tk, 1, 1, $now); bad("given back twice: $k2") if $k2 != $GGONE;
}
sub retry {
  my ($t) = @_;
  my ($sl, $tk) = ($t->{slot}, $t->{ticket}); $t->{slot} = undef; $t->{st} = 'back'; push @old, [$sl, $tk];
  my $want = expect($t, 0);
  my ($k, @to) = call(4, $sl, $tk, $now, $t->{dl}, $t->{blocks});
  answer($t, $k, $want, 'retry', @to);
}
sub opened {
  my ($t) = @_;
  my ($sl, $tk) = ($t->{slot}, $t->{ticket});
  my $r = rand(); my $how = $r < 0.65 ? 0 : $r < 0.85 ? 1 : $r < 0.92 ? 2 : 3;
  if (rand() < 0.1) { my ($k) = call(4, $sl, $tk, $now, $t->{dl}, 0); bad("retry of a slot that is being opened: $nm[$k]") if $k != $GONE; ($k) = call(6, $id, $sl, $tk, 1, 1, $now); bad("give of a slot that is being opened: $k") if $k != $GGONE }
  my $dice = int(rand(2 ** 40));
  my $was = $closed;
  $t->{slot} = undef; $t->{st} = 'back';
  if ($how == 1) { my $half = (1 << 25) * 2 ** ($fails > 5 ? 5 : $fails); my $p = $now + $half + $dice % $half; $pause = $p if $p > $pause; $fails++; $refused = 0 }
  if ($how == 2) { my $p = $now + 1_000_000_000; $pause = $p if $p > $pause; $refused = 1 }
  my $want = $how == 1 ? expect($t, 0) : $closed ? $CLOSED : $how == 0 ? $HAVE : $how == 2 ? $REFUSED : $LATE;
  if ($how == 0 && !$closed) { $fails = 0; $pause = 0; $refused = 0 }
  my ($k, @to) = call(5, $sl, $tk, $how, $now, $t->{dl}, $t->{blocks}, $dice);
  if ($how == 1) { return answer($t, $k, $want, 'opened', @to) }
  bad("opened($how): $nm[$k], due $nm[$want]") if $k != $want; $count{"opened $how $nm[$k]"}++;
  if ($k == $HAVE) { bad("opened: another slot") if $to[0] != $sl || $to[1] != $tk; $t->{slot} = $sl; $t->{st} = 'has' } else { $timeouts++ if $how == 3; gone($t) }
  settle('opened', $to[3]);
}
my $shuts;
sub shut {
  $closed = 1; $shuts++;
  my ($k, @to) = call(7, $now);
  $count{"shut $nm[$k]"}++;
  if (@idle) { bad("shut: $nm[$k] with an idle one") if $k != $HAVE; my $sl = pop @idle; bad("shut: slot $to[0], due $sl") if $to[0] != $sl; newticket($to[1]); my $t = { turn => "s$shuts", slot => $sl, ticket => $to[1], st => 'has', dl => 1e18 }; $task{$t->{turn}} = $t; give($t, 0); return }
  my @seated = grep { defined $_->{seat} } values %task;
  if ($k == $BELL) { bad("a bell is closed while $ringing rings are on their way and " . @seated . " wait") if $ringing || @seated; my ($w) = grep { $bellused{$_} == $to[0] } keys %bellused; bad("a bell that is not there: $to[0]") unless defined $w; delete $bellused{$w} }
  elsif ($k == $DONE) { bad("shut: done with something left") if used() || @seated || %bellused || $ringing; return 1 }
  elsif ($k == $WAIT) { bad("shut: waits for nothing") if !used() && !@seated && !$ringing; bad("shut: $to[0] left, due " . used()) if $to[0] != used() }
  else { bad("shut: $nm[$k]") }
  settle('shut', $to[3]); return 0;
}
my $end = time + $secs;
while (time < $end) {
  $worlds++; %task = (); @idle = (); @old = (); %bellused = (); %ticket = ();
  ($now, $closed, $pause, $refused, $fails, $lastturn, $timeouts, $ringing) = (1000 + int(rand(1e9)), 0, 0, 0, 0, 0, 0, 0);
  my $r = rand(); $most = $r < 0.6 ? 1 + int(rand(4)) : $r < 0.95 ? 1 + int(rand(12)) : 64; $r = rand(); $line = $r < 0.6 ? 1 + int(rand(8)) : $r < 0.95 ? 1 + int(rand(30)) : 256; $blocks = int(rand(6)); $id = 1 + int(rand(1e6)); $bells = (1, 1, 0.5, 0)[rand 4];
  call(0, $id, $most, $line, $blocks); $count{worlds}++;
  my $n = 50 + int(rand(400)); my $pa = 0.1 + rand(0.5); my $shutat = rand() < 0.5 ? int(rand($n)) : $n;
  my $dead = rand() < 0.3 ? 0.5 : 0.1;
  for my $i (0 .. $n + 100000) {
    my $done;
    if ($i >= $shutat) { $done = shut() if $i == $shutat || rand() < 0.3 }
    if ($done) { last }
    my @t = values %task;
    my @doers = grep { $_->{st} eq 'has' || $_->{st} eq 'opens' || $_->{awake} || $_->{until} <= $now } @t;
    if ($ringing && rand() < 0.3) { call(9); $ringing-- }
    if (rand() < $pa && $i < $n) { ask() }
    elsif (@doers && rand() < 0.85) {
      my $t = $doers[rand @doers];
      if ($t->{st} eq 'has') { if (rand() < $dead && $t->{turn} !~ /s/) { retry($t) } else { give($t, rand() < 0.85 ? 1 : 0) } }
      elsif ($t->{st} eq 'opens') { opened($t) }
      else { look($t) }
    }
    else {
      # time: a little, or to the next moment somebody wakes by himself
      my @u = sort { $a <=> $b } map { $_->{until} } grep { !$_->{awake} && defined $_->{seat} && $_->{until} > $now } @t;
      if (@u && !@doers && $u[0] < 1e17) { $now = $u[0] } else { $now += int(rand(rand() < 0.3 ? 5e7 : 1e6)) }
    }
    # when the time passes the end of a pause nobody gets anything by himself: the first in line looks
    alive();
    figures() if rand() < 0.1;
    bad("a world without an end: " . join(' ', map { "$_->{turn}:$_->{st}:$_->{until}" } values %task)) if $i > $n + 90000;
  }
}
kill 9, $pid;
print "ok seed $seed: $worlds worlds, $steps steps; ", join(', ', map { "$_ $count{$_}" } sort keys %count), "\n";
