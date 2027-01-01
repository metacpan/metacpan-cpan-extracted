use strict;
use warnings;
use Test::More;
use Digest::SHA qw(sha256_hex);
use File::Temp qw(tempdir);
use JSON::PP qw(encode_json);

my $dir=tempdir(CLEANUP=>1);
my %files=('MENU.PRG'=>"\x01\x1c".('a' x 510), 'PERL128.PRG'=>"\x01\x1c".('b' x 1022));
my %manifest;
sub write_file {
    my ($name,$body)=@_;
    open my $f,'>:raw',"$dir/$name" or die $!;
    print {$f} $body;
    close $f or die $!;
}
for my $name (keys %files) {
    my $body=$files{$name};
    write_file($name,$body);
    $manifest{uc $name}={name=>$name,size=>length $body,sha256=>sha256_hex($body)};
}
write_file('manifest.json',encode_json(\%manifest));
write_file('index.html','<html>Perl128</html>');
sub cgi {
    my (%env)=@_;
    local %ENV=(%ENV,REQUEST_METHOD=>'GET',QUERY_STRING=>'',PATH_INFO=>'',
        HTTP_ACCEPT=>'*/*',HTTP_RANGE=>'',HTTP_IF_RANGE=>'',PETSGI_PERL128_ROOT=>$dir,%env);
    open my $f,'-|',$^X,'cgi-bin/perl128.cgi' or die $!;
    binmode $f;
    local $/;
    my ($h,$b)=split /\r\n\r\n/,<$f>,2;
    close $f or die $!;
    return ($h,$b//'');
}
my ($h,$b)=cgi();
like $h,qr/200 OK/,'native default';
is $b,$files{'MENU.PRG'},'binary menu';
($h,$b)=cgi(HTTP_ACCEPT=>'text/html');
like $h,qr/Content-Type: text\/html/,'browser';
is $b,'<html>Perl128</html>','browser contents';
($h,$b)=cgi(PATH_INFO=>'/perl128.prg',HTTP_ACCEPT=>'text/html',HTTP_RANGE=>'bytes=256-511');
like $h,qr/206 Partial Content/,'byte range';
like $h,qr/Content-Range: bytes 256-511\/1024/,'total';
like $h,qr/Content-Length: 256\r/,'range length';
is $b,substr($files{'PERL128.PRG'},256,256),'byte-exact';
($h,$b)=cgi(PATH_INFO=>'/PERL128.PRG',REQUEST_METHOD=>'HEAD');
like $h,qr/Content-Length: 1024\r/,'HEAD size';
is $b,'','HEAD empty';
($h,$b)=cgi(PATH_INFO=>'/PERL128.PRG',HTTP_RANGE=>'bytes=-4');
is $b,'bbbb','suffix';
($h,$b)=cgi(PATH_INFO=>'/PERL128.PRG',HTTP_RANGE=>'bytes=1024-');
like $h,qr/416 Range Not Satisfiable/,'past end rejected';
like $h,qr/Content-Range: bytes \*\/1024/,'unsatisfied length';
($h,$b)=cgi(PATH_INFO=>'/PERL128.PRG',REQUEST_METHOD=>'POST');
like $h,qr/405 Method Not Allowed/,'read only';
for my $path ('/../manifest.json','/manifest.json','/index.html','/bad.PRG','/PERL128.PRG/other','/PERLDOC.PRG','/PROVE.PRG') {
    ($h,$b)=cgi(PATH_INFO=>$path);
    like $h,qr/404 Not Found/,"reject $path";
}
($h,$b)=cgi(PATH_INFO=>'/PERL128.PRG',HTTP_RANGE=>'bytes=256-511',HTTP_IF_RANGE=>'"old"');
like $h,qr/200 OK/,'stale If-Range returns full response';
is $b,$files{'PERL128.PRG'},'full data';
open my $m,'-|',$^X,'server/c128/perl128/menu.pl' or die $!;
binmode $m;
local $/;
my $menu=<$m>;
close $m or die $!;
is unpack('v',$menu),0x1c01,'native BASIC 7 address';
like $menu,qr/PERL128  0\.03/,'menu version';
like $menu,qr/PERLDOC128[.]PRG/,'ABI 3 native perldoc filename';
like $menu,qr/PROVE128[.]PRG/,'ABI 3 native prove filename';
unlike $menu,qr/(?:PERLDOC|PROVE)[.]PRG/,'no legacy utility names';
like $menu,qr/HTTP:\/\/PETSGI\.ORG\/PERL128\.CGI\//,'menu endpoint';
done_testing;
