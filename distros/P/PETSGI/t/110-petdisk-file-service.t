use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use PETSGI::App::PETdiskFiles;
use PETSGI::Binding::PETdiskMax;
my $root=tempdir(CLEANUP=>1);
sub write_file {my($name,$data)=@_;open my $f,'>:raw',"$root/$name" or die $!;print {$f} $data;close $f}
write_file('HELLO.PRG',"\x01\x04HELLO");write_file('secret.txt','unlisted');write_file('disk.d64','Z'x1024);
my $binding=PETSGI::Binding::PETdiskMax->new;
my $ro=PETSGI::App::PETdiskFiles->new(root=>$root,profile=>'petdisk-max',read_only=>1);
my $rw=PETSGI::App::PETdiskFiles->new(root=>$root,profile=>'petdisk-max');
sub req {
    my($app,$method,$query,$body)=@_;
    my $r=$binding->normalize(method=>$method,query=>$query,body=>$body//'');
    return $binding->encode_response($app->call($r),$r);
}
is req($ro,'GET',{d=>1,p=>0})->{body},"DISK.D64\nHELLO.PRG\n\n",'directory allowlist and format';
is req($ro,'GET',{file=>'hello.prg',l=>1})->{body},"7\r\n",'case-insensitive stat';
is req($ro,'GET',{file=>'hello.prg',s=>2,e=>7})->{body},'HELLO','range';
is req($ro,'GET',{file=>'secret.txt'})->{status},400,'unlisted file blocked';
is req($ro,'GET',{file=>'../HELLO.PRG'})->{status},400,'traversal rejected';
is req($ro,'PUT',{f=>'HELLO.PRG',n=>1},'NO')->{status},405,'public read-only disk';
for my $op(qw(create append update)) {
    is req($rw,'GET',{op=>$op,f=>'HELLO.PRG'})->{status},405,"GET $op denied";
}
is req($rw,'PUT',{f=>'hello.prg',n=>1},'NEW')->{status},200,'replacement works';
is req($rw,'PUT',{f=>'HELLO.PRG'},'X')->{status},200,'append';
is req($rw,'GET',{file=>'HELLO.PRG'})->{body},'NEWX','case-consistent write';
is req($rw,'PUT',{f=>'disk.d64',u=>1,s=>510,e=>513},'XYZ')->{status},200,'block update';
is req($rw,'GET',{file=>'disk.d64',s=>509,e=>514})->{body},'ZXYZZ','block bytes';
like req($ro,'GET',{file=>'TIME'})->{body},qr/^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d\n$/,'TIME';
done_testing;
