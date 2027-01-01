use strict;
use warnings;
use Test::More;
use PETSGI::HTTPRange qw(byte_range);
use PETSGI::Binding::Meatloaf;
use PETSGI::Response;
use PETSGI::App::IECLab;
use PETSGI::Context;
use PETSGI::Target::IEC;
my $data=join('',map {chr($_%256)} 0..1023);
my $binding=PETSGI::Binding::Meatloaf->new(target=>'c64');
my $r=PETSGI::Response->bytes($data);
my $joined='';
for my $lo (0,256,512,768) {
    my $req=$binding->normalize(method=>'GET',path=>'/TEST.PRG',headers=>{range=>"bytes=$lo-".($lo+255)});
    my $encoded=$binding->encode_response($r,$req);
    is $encoded->{status},206,'partial GET';
    is $encoded->{headers}{'Content-Range'},"bytes $lo-".($lo+255).'/1024','inclusive range';
    is $encoded->{headers}{'Content-Length'},256,'exact content length';
    $joined.=$encoded->{body};
}
is $joined,$data,'four firmware-size segments reassemble';
for my $case (['bytes=-20',206,20],['bytes=1000-',206,24],['bytes=1000-9999',206,24],['bytes=1024-',416,0],['bytes=20-1',416,0],['bytes=1-2,4-5',416,0]) {
    my %h;my ($status,$body)=byte_range('GET',$case->[0],undef,$data,\%h);
    is $status,$case->[1],$case->[0];is length($body),$case->[2],'length';
}
my %h;my ($status,$body)=byte_range('GET','bytes=0-255','"old"',$data,\%h);
is $status,200,'stale If-Range gets full entity';is $body,$data,'full representation';
($status,$body)=byte_range('HEAD','bytes=0-255',undef,$data,\%h);
is $status,200,'HEAD describes full representation';is $h{'Content-Length'},1024,'full HEAD length';
for my $id (qw(c64 c128 c64u x16)) {
    my $t=PETSGI::Target::IEC->new(id=>$id);
    my $ctx=PETSGI::Context->new(target=>$t);
    for my $size (255,256,257,512,1024,4096,8192,16384) {
        my $b=PETSGI::App::IECLab::_size_probe($ctx,$size)->prg;
        is length($b),$size,"$id $size exact size";
        is unpack('v',$b),$t->basic_start,'correct address';
        my $off=2;my $valid=1;
        while (my $next=unpack('v',substr($b,$off,2))) {
            my $n=$next-$t->basic_start+2;
            if ($n<$off+6 || $n+2>length($b) || substr($b,$n-1,1) ne "\0") {$valid=0;last}
            $off=$n;
        }
        ok $valid && $off+2==length($b),'valid chain';
    }
}
done_testing;
