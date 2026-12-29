#!/usr/bin/perl
# cut.pl LPORT DPORT: a proxy. After the login (the first ReadyForQuery to the client) the connection
# named cK (application_name) is cut when K bytes have gone to the server, sK when K bytes have
# gone to the client; a flight with /*skip*/ in it does not count. nK: after K*0.2 ms from the first
# byte of the flight the SERVER session is killed (pg_terminate_backend through psql is slow: SIGTERM to the backend).
# mK: the SERVER session is killed behind the K-th WHOLE message to the server (a point in the walk, not a time: the same on a slow machine; used by serieswk mode n). aK: the connection is cut behind the K-th WHOLE message to the server (the messages are forwarded whole, one after the other), bK: behind the K-th whole message to the client.
# CUT_NEVER=1: the proxy only forwards (a tool broken on purpose: every suite that needs a cut must turn red, tests/sabotage.sh).
# CUT_PIECES=FILE: after every Flush message that the client sends (a batch sends one after each piece but its last) one line `app NAME flush N` is appended to FILE: the number of pieces of a batch, counted at the proxy (tests/serieskill.sh).
# CUT_TAGS=FILE: the letter of every message of the server after the login, one line `app NAME X` each, before it is passed on (tests/copycut.sh: did "COPY n" come before the error?).
# gK: like sK, but the bytes are counted from the answer to the first flight with /*go*/ in it (after its ReadyForQuery), so that what came before does not count.
use strict; use warnings; use IO::Socket::INET; use IO::Select; use Socket; use Time::HiRes qw(time sleep);
$SIG{CHLD}='IGNORE'; $SIG{PIPE}='IGNORE'; my($lp,$dp)=@ARGV;
# CUT_SMALL=1: the listening socket looks like a real network (as tests/seriesnet/srvn.pl): TCP_MAXSEG 536 and buffers of 4096, set before listen(); the client's sends then block
my $L;
if($ENV{CUT_SMALL}){ $L=IO::Socket::INET->new(Proto=>'tcp',ReuseAddr=>1) or die $!; setsockopt($L,6,2,536) or die "maxseg $!"; setsockopt($L,SOL_SOCKET,SO_RCVBUF,4096) or die $!; setsockopt($L,SOL_SOCKET,SO_SNDBUF,4096) or die $!;
  bind($L,sockaddr_in($lp,inet_aton('127.0.0.1'))) or die "bind $!"; listen($L,64) or die $! }
else { $L=IO::Socket::INET->new(LocalAddr=>'127.0.0.1',LocalPort=>$lp,Listen=>64,ReuseAddr=>1) or die $! }
# CUT_LOG=FILE: the time of every SIGTERM of mode m, in milliseconds since the epoch (where did 3.3 s go: the server's FATAL in its own log has the same clock)
sub cutlog { return unless $ENV{CUT_LOG}; my ($w,$p)=@_; open(my $f,'>>',$ENV{CUT_LOG}) or return; printf $f "%s %d %.3f\n",$w,$p,time*1000; close $f }
sub wr { my($s,$d)=@_; my $o=0; while($o<length $d){ my $w=syswrite($s,$d,length($d)-$o,$o); return 0 unless defined $w; $o+=$w } 1 }
while(1){ my $c=$L->accept or next; if(fork){ close $c; next } close $L;
  my $s=IO::Socket::INET->new(PeerAddr=>'127.0.0.1',PeerPort=>$dp) or exit; for($c,$s){ setsockopt($_,6,1,1) }
  my $in=''; sysread($c,$in,65536);
  # a CancelRequest (the first eight bytes say so): what the proxy does with it is in the file CK_CTL, read now: `-` passes it on and waits for the server to close; cN: the first N bytes only, then both sides closed; rN: the first N bytes, then the client's side is RESET;
  # eN: all of it, then the client's side is reset when the server closes; dN: N milliseconds late; h: all of it, and the connection is held open for good (the server closes its side, nothing is passed back)
  if(length($in)>=8 && unpack('N',substr($in,4,4))==80877102){ my $ctl=''; if($ENV{CK_CTL} && open(my $cf,'<',$ENV{CK_CTL})){ $ctl=<$cf>; $ctl='' unless defined $ctl; close $cf } chomp $ctl; my($cm,$cn)=$ctl=~/^(\D?)(\d*)$/; $cm='-' unless defined $cm && length $cm; $cn=0 unless length($cn//'');
    if($cm eq 'c'){ wr($s,substr($in,0,$cn)); exit } if($cm eq 'r'){ wr($s,substr($in,0,$cn)); setsockopt($c,SOL_SOCKET,SO_LINGER,pack('ii',1,0)); exit }
    sleep($cn/1000) if $cm eq 'd'; wr($s,$in); my $b; if($cm eq 'h'){ sysread($s,$b,65536); sleep 3600; exit } sysread($s,$b,65536); if($cm eq 'e'){ setsockopt($c,SOL_SOCKET,SO_LINGER,pack('ii',1,0)) } exit }
  my($m,$k)=$in=~/application_name\0(.)(\d+)\0/; $m='-' if $ENV{CUT_NEVER}; wr($s,$in); my $pid=0; my $lg='';
  while($lg!~/Z\x00\x00\x00\x05I$/){ my $b; sysread($s,$b,65536) or exit; $lg.=$b; wr($c,$b) } $pid=unpack('N',$1) if $lg=~/K\0\0\0\x0c(....)/s;
  my $sel=IO::Select->new($c,$s); my $tb=''; my ($pb,$pn)=('',0); my($up,$down)=(0,0); my $skip=0; my $t0; my ($ab,$bb,$am,$bm)=('','',0,0); my $go=0; my $msk=0; my $armed=($m eq 'g')?0:1;
  while(1){ my $to; if($m eq 'n'&&$t0){ $to=$t0+$k*0.0002-time; if($to<=0){ kill 'TERM',$pid; $m='-'; next } }
    my @r=$sel->can_read($to);
    for my $f (@r){ my $b; my $n=sysread($f,$b,65536);
      if(!$n){ exit }
      if($ENV{CUT_TAGS} && $f==$s){ $tb.=$b; open(my $tf,'>>',$ENV{CUT_TAGS}) or die; while(length($tb)>=5){ my $l=1+unpack('N',substr($tb,1,4)); last if length($tb)<$l; print $tf "app $m$k ",substr($tb,0,1),"\n"; substr($tb,0,$l)='' } close $tf }
      if($m eq 'a' && $f==$c){ $ab.=$b; while(length($ab)>=5){ my $l=1+unpack('N',substr($ab,1,4)); last if length($ab)<$l; wr($s,substr($ab,0,$l)); substr($ab,0,$l)=''; $am++; if($am>=$k){ exit } } next }
      if($m eq 'm' && $f==$c){ if($b=~m{/\*skip\*/}){ $msk=1; wr($s,$b); next } $ab.=$b; while(length($ab)>=5){ my $l=1+unpack('N',substr($ab,1,4)); last if length($ab)<$l; wr($s,substr($ab,0,$l)); substr($ab,0,$l)=''; $am++; if($am>=$k){ cutlog('term',$pid); kill 'TERM',$pid; $m='-'; last } } if($m eq '-'){ wr($s,$ab); $ab='' } next }
      if($m eq 'b' && $f==$s){ $bb.=$b; while(length($bb)>=5){ my $l=1+unpack('N',substr($bb,1,4)); last if length($bb)<$l; wr($c,substr($bb,0,$l)); substr($bb,0,$l)=''; $bm++; if($bm>=$k){ exit } } next }
      if($f==$c){ if($ENV{CUT_PIECES}){ $pb.=$b; while(length($pb)>=5){ my($pt,$pl)=unpack('aN',$pb); last if length($pb)<1+$pl; substr($pb,0,1+$pl)=''; if($pt eq 'H'){ $pn++; if(open(my $pf,'>>',$ENV{CUT_PIECES})){ print $pf "app $m$k flush $pn\n"; close $pf } } } } if($m eq 'g'&&$b=~m{/\*go\*/}){ $go=1 } if($b=~m{/\*skip\*/}){ $skip=1; wr($s,$b); next } $t0||=time;
        if($m eq 'c'&&$up+$n>=$k){ wr($s,substr($b,0,$k-$up)); sleep 0.001 if $k%2; exit } $up+=$n; wr($s,$b) }
      else { if($msk){ wr($c,$b); $msk=0 if $b=~/Z\x00\x00\x00\x05[IT]$/; next } if($skip){ wr($c,$b); $skip=0 if $b=~/Z\x00\x00\x00\x05T$/; next }
        if($go&&$b=~/Z\x00\x00\x00\x05[IT]$/){ $go=0; $armed=1; $down=0; wr($c,$b); next } if(($m eq 's'||$m eq 'g')&&$armed&&$down+$n>=$k){ wr($c,substr($b,0,$k-$down)); exit } $down+=$n; wr($c,$b) } } } }
