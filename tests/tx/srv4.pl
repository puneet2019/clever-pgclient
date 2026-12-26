#!/usr/bin/perl
# srv4.pl PORT: a scripted server; the user name says how COMMIT (or another statement) is answered. See M below.
# From with `C:goodthen` added (the first COMMIT is answered right, the later ones as `lower`).
use strict; use warnings; use IO::Socket::INET; use Time::HiRes qw(sleep time);
$SIG{CHLD}='IGNORE'; $SIG{PIPE}='IGNORE';
my $L=IO::Socket::INET->new(LocalAddr=>'127.0.0.1',LocalPort=>$ARGV[0],Listen=>128,ReuseAddr=>1) or die "listen $!";
sub m1 { my($t,$b)=@_; $t.pack('N',length($b)+4).$b }
sub par { m1('S',"$_[0]\0$_[1]\0") }
sub e { my($c,$s)=@_; $s//='ERROR'; m1('E',"S$s\0V$s\0C$c\0Mm\0\0") }
sub t { m1('C',"$_[0]\0") } sub z { m1('Z',$_[0]) }
sub fields { m1('T',pack('n',1)."c\0".pack('NnNnNn',0,0,20,8,0xffffffff,0)) }
my $N=m1('N',"SNOTICE\0VNOTICE\0C00000\0Mn\0\0");
my $P=m1('1','').m1('2','').m1('t',pack('n',0)).m1('n','');
# the whole answer to COMMIT, by mode
my %M=(
 good=>$P.t('COMMIT').z('I'), tagT=>$P.t('COMMIT').z('T'), tagE=>$P.t('COMMIT').z('E'),
 lower=>$P.t('commit').z('I'), space=>$P.t('COMMIT ').z('I'), num=>$P.t('COMMIT 0').z('I'), long=>$P.t('COMMITX').z('I'), short=>$P.t('COMMI').z('I'), empty=>$P.t('').z('I'),
 rbI=>$P.t('ROLLBACK').z('I'), rbT=>$P.t('ROLLBACK').z('T'), rbE=>$P.t('ROLLBACK').z('E'),
 cancelE=>e('57014').z('E'), serE=>e('40001').z('E'), serI=>$P.e('40001').z('I'), serT=>$P.e('40001').z('T'),
 tagser=>$P.t('COMMIT').e('40001').z('I'), tagserE=>$P.t('COMMIT').e('40001').z('E'), sertag=>$P.e('40001').t('COMMIT').z('I'),
 two=>$P.t('COMMIT').t('COMMIT').z('I'), begin=>$P.t('BEGIN').z('I'), emptyq=>$P.m1('I','').z('I'), susp=>$P.m1('s','').z('I'),
 notice=>$N.$P.$N.t('COMMIT').$N.z('I'), fatal=>$P.e('40001','FATAL'), fatal2=>$P.t('COMMIT').e('57P01','FATAL'),
 row=>m1('1','').m1('2','').m1('t',pack('n',0)).fields().m1('D',pack('nNq>',1,8,7)).t('COMMIT').z('I'),
 tagcut=>$P.t('COMMIT'), nothing=>'', stX=>$P.t('COMMIT').z('X'), onlyz=>z('I'), stI2=>$P.t('COMMIT').z('I').z('I'),
);
sub rdn { my($s,$n)=@_; my $b=''; while(length($b)<$n){ my $r=sysread($s,$b,$n-length($b),length $b); return undef unless $r } $b }
while(1){ my $s=$L->accept or next; if(fork){ close $s; next } close $L; setsockopt($s,6,1,1);
  my $h=rdn($s,4)//exit; my $b=rdn($s,unpack('N',$h)-4)//exit; my %p=split /\0/,substr($b,4); my $u=$p{user}; my $cnt=0; my($what,$mode)=split /:/,$u;
  syswrite($s,m1('R',pack('N',0)).par('client_encoding','UTF8').m1('K',pack('NN',1,2)).z('I')); my $st='I';
  while(1){ my @q; my $n=0;
    while(1){ my $hd=rdn($s,5)//exit; my($t,$l)=unpack('aN',$hd); my $x=$l>4?rdn($s,$l-4)//exit:''; exit if $t eq 'X'; push @q,(split /\0/,$x,3)[1] if $t eq 'P'; last if $t eq 'S' }
    my $o='';
    if(@q==2){ # BEGIN and a statement
      if($what eq 'B'){ my $m=$mode;
        if($m eq 'berr'){ $o.=e('25006').z('I') }
        elsif($m eq 'btagrb'){ $o.=m1('1','').m1('2','').t('ROLLBACK').$P.t('INSERT 0 1').z('T') }
        elsif($m eq 'stI'){ $o.=m1('1','').m1('2','').t('BEGIN').$P.t('INSERT 0 1').z('I') }
        elsif($m eq 'stE'){ $o.=m1('1','').m1('2','').t('BEGIN').$P.t('INSERT 0 1').z('E') }
        elsif($m eq 'commit'){ $o.=m1('1','').m1('2','').t('BEGIN').$P.t('COMMIT').z('T') }
        elsif($m eq 'errT'){ $o.=m1('1','').m1('2','').t('BEGIN').$P.e('23505').z('T') }
        elsif($m eq 'errI'){ $o.=m1('1','').m1('2','').t('BEGIN').$P.e('40001').z('I') }
        syswrite($s,$o); next }
      $o=m1('1','').m1('2','').t('BEGIN'); $st='T'; shift @q }
    my $q=$q[0];
    if($q eq 'COMMIT' && $what eq 'C'){ exit if $mode eq 'nothing'; my $mm=$mode; $mm=($cnt++?'lower':'good') if $mode eq 'goodthen'; syswrite($s,$M{$mm}); $M{$mm}=~/Z....(.)$/s; $st=$1//'I'; if($mode=~/fatal|tagcut/){ exit } next }
    if($q eq 'ROLLBACK' && $what eq 'R'){ my %r=(tagI=>$P.t('ROLLBACK').z('I'),tagT=>$P.t('ROLLBACK').z('T'),err=>e('XX000').z('E'),odd=>$P.t('COMMIT').z('I'),cut=>'');
      exit if $mode eq 'cut'; syswrite($s,$r{$mode}); next }
    if($q=~/^FAIL/ && $st eq 'T'){ $o.=e('23505'); $st='E' } elsif($q eq 'COMMIT'||$q eq 'ROLLBACK'){ my $w=$st eq 'E'?'ROLLBACK':$q; $o.=$P.t($w); $st='I' } else { $o.=$P.t('INSERT 0 1') }
    $o.=par('client_encoding','LATIN1') if $what eq 'E' && $q=~/^INSERT/;
    syswrite($s,$o.z($st)) } }
