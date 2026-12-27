#!/usr/bin/perl
# srv5.pl PORT: user G:SEED: one result a flight, types and bytes from the seed (gt/main.clvr computes the same)
use strict; use warnings; use IO::Socket::INET; use Time::HiRes qw(sleep);
$SIG{CHLD}='IGNORE'; $SIG{PIPE}='IGNORE';
my $L=IO::Socket::INET->new(LocalAddr=>'127.0.0.1',LocalPort=>$ARGV[0],Listen=>128,ReuseAddr=>1) or die "listen $!";
sub m1 { my($t,$b)=@_; $t.pack('N',length($b)+4).$b }
sub rdn { my($s,$n)=@_; my $b=''; while(length($b)<$n){ my $r=sysread($s,$b,$n-length($b),length $b); return undef unless $r } $b }
my @T=(21,23,20,700,701,16,25,17,1700,26,23,20,701,2950,1082,1114,1184); my %W=(21,2,23,4,20,8,700,4,701,8,16,1,25,5,17,3,1700,8,26,4,2950,16,1082,4,1114,8,1184,8);
sub val { my($sd,$r,$c,$t)=@_; my $m=($sd+$r*3+$c*5)%11; return undef if $m==0; my $w=$W{$t}; my $n=$m==1?($r+$c)%10:$w;
  return join '',map{chr(97+($sd+$r+$c+$_)%26)}0..$n-1 if $t==25;
  my @b=map{ $m==2?255:$m==3?($_==0?128:0):$m==4?($_==0?127:255):$m==5?0:($sd*31+$r*17+$c*101+$_*$_*7+$r*$c)%256 }0..$n-1; @b=map{$_%2}@b if $t==16&&$n==1&&($m>5||$m==1); pack('C*',@b) }
sub notice { m1('N',"SNOTICE\0VNOTICE\0C00000\0M".('n'x$_[0])."\0\0") }
sub wr { my($s,$d)=@_; my $o=0; while($o<length $d){ my $w=syswrite($s,$d,length($d)-$o,$o); return 0 unless defined $w; $o+=$w } 1 }
while(1){ my $s=$L->accept or next; if(fork){ close $s; next } close $L; setsockopt($s,6,1,1);
  my $h=rdn($s,4)//exit; my $b=rdn($s,unpack('N',$h)-4)//exit; my %p=split /\0/,substr($b,4); my($sd)=$p{user}=~/G:(\d+)/;
  wr($s,m1('R',pack('N',0)).m1('S',"client_encoding\0UTF8\0").m1('K',pack('NN',1,2)).m1('Z','I'));
  while(1){ while(1){ my $hd=rdn($s,5)//exit; my($t,$l)=unpack('aN',$hd); rdn($s,$l-4)//exit if $l>4; exit if $t eq 'X'; last if $t eq 'S' }
    srand($sd); my $w=1+$sd%9; my @t=map{$T[($sd+$_*$_+$_)%17]}0..$w-1; my $n=($sd*37)%150; my $f=$sd%2;
    my $d=m1('1','').m1('2','').m1('t',pack('n',0)).m1('T',pack('n',$w).join('',map{"c$_\0".pack('NnNnNn',0,0,$t[$_],$W{$t[$_]},0xffffffff,0)}0..$w-1));
    for my $r (0..$n-1){ $d.=notice(int rand 200) if $sd%3 && rand()<0.1; $d.=m1('D',pack('n',$w).join('',map{my $v=val($sd,$r,$_,$t[$_]); defined $v?pack('N',length $v).$v:pack('N',0xffffffff)}0..$w-1)) }
    $d.=m1('C',"SELECT $n\0").m1('Z','I'); my $o=0;
    while($o<length $d){ my $k=$sd%5==0?length $d:1+int rand($sd%5==1?60:5000); wr($s,substr($d,$o,$k)) or exit; $o+=$k; sleep 0.0003 if rand()<0.3 } $sd++ } }
