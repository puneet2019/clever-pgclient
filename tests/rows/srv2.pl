#!/usr/bin/perl
# srv2.pl PORT: a scripted server. The user name picks the script:
#   R:SEED  results made from a seed, cut into random pieces, notices between the rows (the rows of the batch)
#   O:SEED  one row between notices; T:K:MS  K rows, MS ms apart, then silence
#   F:Z     notices of Z bytes without end; W:  rows without end
#   X:N     one row of N columns (V10)
# From with W and X added.
use strict; use warnings; use IO::Socket::INET; use Time::HiRes qw(sleep time);
$SIG{CHLD}='IGNORE'; $SIG{PIPE}='IGNORE';
my $L=IO::Socket::INET->new(LocalAddr=>'127.0.0.1',LocalPort=>$ARGV[0],Listen=>128,ReuseAddr=>1) or die "listen $!";
sub m1 { my($t,$b)=@_; $t.pack('N',length($b)+4).$b }
sub par { m1('S',"$_[0]\0$_[1]\0") }
sub notice { m1('N',"SNOTICE\0VNOTICE\0C00000\0M".('n'x$_[0])."\0\0") }
sub fields { my $k=shift; my $b=pack('n',$k); $b.="c$_\0".pack('NnNnNn',0,0,25,0xffff,0xffffffff,1) for 0..$k-1; m1('T',$b) }
sub row { my $b=pack('n',scalar @_); for(@_){ $b.= defined $_ ? pack('N',length $_).$_ : pack('N',0xffffffff) } m1('D',$b) }
my $AL=join('',map{chr(97+$_%26)}0..60000);
sub val { my($s,$r,$c)=@_; my $h=($s*7919+$r*104729+$c*1299709+$r*$c*31)%1000; return undef if $h<150; return '' if $h<230; my $n=$h>=995 ? 17000+$h*13 : $h%90; substr($AL,$h%26,$n) }
my $RFQ=m1('Z','I'); my $LOGIN=m1('R',pack('N',0)).par('client_encoding','UTF8').m1('K',pack('NN',1,2)).$RFQ;
sub rdn { my($s,$n)=@_; my $b=''; while(length($b)<$n){ my $r=sysread($s,$b,$n-length($b),length $b); return undef unless $r } $b }
sub flight { my $s=shift; while(1){ my $h=rdn($s,5)//return; my($t,$l)=unpack('aN',$h); my $b=$l>4?rdn($s,$l-4)//return:''; return 1 if $t eq 'S'; return if $t eq 'X' } }
sub wr { my($s,$d)=@_; my $o=0; while($o<length $d){ my $w=syswrite($s,$d,length($d)-$o,$o); return 0 unless defined $w; $o+=$w } 1 }
sub pieces { my($s,$d)=@_; my $o=0; my $m=int rand 5; while($o<length $d){ my $n=$m==0?1+int rand 200:$m==1?16384:$m==2?1+int rand 40000:$m==3?16384-int(rand 3):length $d; wr($s,substr($d,$o,$n)) or return 0; $o+=$n; sleep(rand 0.002) if $m!=4 && rand()<($m==0?0.05:0.5) } 1 }
while(1){ my $s=$L->accept or next; if(fork){ close $s; next } close $L; setsockopt($s,6,1,1); 
  my $h=rdn($s,4)//exit; my $b=rdn($s,unpack('N',$h)-4)//exit; my %p=split /\0/,substr($b,4); my $u=$p{user}; srand(1); wr($s,$LOGIN);
  if($u=~/^R:(\d+)/){ my $sd=$1; while(flight($s)){ srand($sd); my $w=$sd%7==6?100:1+$sd%6; my $n=($sd*37)%400; my $pn=(0,0.02,0.3)[$sd%3];
      my $d=m1('1','').m1('2','').m1('t',pack('n',0)).fields($w); for my $r (0..$n-1){ $d.=notice(int rand 60) if rand()<$pn; my $q=row(map{val($sd,$r,$_)}0..$w-1); $d.=$q } 
      $d.=notice(5) if $pn; $d.=m1('C',"SELECT $n\0").$RFQ; pieces($s,$d) or exit; $sd++ } exit }
  if($u=~/^O:(\d+)/){ my $sd=$1; while(flight($s)){ srand($sd); my $w=1+$sd%6; my $d=m1('1','').m1('2','').m1('t',pack('n',0)).fields($w); $d.=notice(int rand 3000) for 1..rand 30; $d.=row(map{val($sd,0,$_)}0..$w-1);
      $d.=notice(int rand 3000) for 1..rand 30; $d.=m1('C',"SELECT 1\0").$RFQ; pieces($s,$d) or exit; $sd++ } exit }
  if($u=~/^T:(\d+):(\d+)/){ my($k,$ms)=($1,$2); while(flight($s)){ wr($s,m1('1','').m1('2','').m1('t',pack('n',0)).fields(1)); for(1..$k){ wr($s,row("v$_")) or exit; sleep $ms/1000 } sleep 30 } exit }
  if($u=~/^F:(\d+)/){ my $z=$1; flight($s); wr($s,m1('1','').m1('2','').m1('t',pack('n',0)).fields(1)); my $x=notice($z)x(1+int(100000/($z+30))); while(wr($s,$x)){} exit }
  if($u=~/^W:/){ flight($s); wr($s,m1('1','').m1('2','').m1('t',pack('n',0)).fields(1)); my $x=row("v")x3000; while(wr($s,$x)){} exit }
  if($u=~/^X:(\d+)/){ my $k=$1; while(flight($s)){ my $d=m1('1','').m1('2','').m1('t',pack('n',0)).fields($k).row(map{'a'}1..$k).m1('C',"SELECT 1\0").$RFQ; pieces($s,$d) or exit } exit }
  exit }
