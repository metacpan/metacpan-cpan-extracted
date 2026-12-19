use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use Digest::SHA qw(sha256_hex);
use JSON::PP qw(encode_json decode_json);
use PETSGI::Target::X16 ();
my $root = tempdir(CLEANUP => 1);
sub stub {
    my ($length) = @_;
    my $line = "\x9e2061";
    my $bytes = pack('vvv',0x0801,0x080b,10) . $line . "\0\0\0\x60";
    return $bytes . "\xea" x ($length-length($bytes));
}
for my $size (4096,4097,32767,32768,35006,38657,38658) {
    for my $loader (3,4) {
        my $ok = eval { PETSGI::Target::X16::validate_prg(stub($size), 'basic-stub', $loader) };
        is !!$ok, !!($size <= ($loader == 3 ? 4096 : 38657)), "stub $size bytes loader $loader";
    }
}
my $program = stub(35006);
ok !eval { PETSGI::Target::X16::validate_prg($program, 'basic', 4) }, 'large interactive page rejected';
for my $bad (
    "\x00" . substr($program,1),
    substr($program,0,2) . "\xff\xff" . substr($program,4),
    substr($program,0,7) . '9999' . substr($program,11),
) {
    ok !eval { PETSGI::Target::X16::validate_prg($bad, 'basic-stub', 4) }, 'bad stub rejected';
}
sub write_file {
    my ($path,$body) = @_;
    open my $out, '>:raw', $path or die $!;
    print {$out} $body;
    close $out or die $!;
}
my $url='https://example.test/download';
my $hash=sha256_hex($program);
write_file("$root/input.prg",$program);
write_file("$root/feed.json",encode_json({schema_version=>1,programs=>[
    {appid=>'big',name=>'Big Program',category=>'Games',packages=>[{format=>'prg',url=>$url}]}
]}));
write_file("$root/review.json",encode_json({big=>{1=>{url=>$url,file=>"$root/input.prg",sha256=>$hash,launch=>'basic-stub'}}}));
write_file("$root/audit.json",encode_json({$url=>'Exceeds loader limit (35,006 bytes)'}));
is system($^X,'server/x16/apps/x16files/prepare-x16files.pl',"$root/feed.json","$root/review.json",$root,"$root/audit.json"),0,'large reviewed PRG published';
open my $index,'<:raw',"$root/index.json" or die $!;
my $raw = do { local $/; <$index> }; close $index;
my $record=decode_json($raw)->[0]{packages}[0];
is $record->{minimum_loader},4,'large standalone requires loader 4';
is $record->{status},'Runnable','review supersedes old audit';
is $record->{size},35006,'indexed byte length';
my $page='x'.substr(sha256_hex($raw),0,12).'-all-1-1-t-p1';
sub request {
    my ($loader) = @_;
    local %ENV = (%ENV, REQUEST_METHOD=>'GET',QUERY_STRING=>"page=$page",
        GATEWAY_INTERFACE=>'CGI/1.1',SERVER_PROTOCOL=>'HTTP/1.0',
        HTTP_X_PETSGI_LOADER=>$loader,PETSGI_X16FILES_ROOT=>$root);
    open my $pipe,'-|',$^X,'cgi-bin/x16/serialcard/x16files.cgi' or die $!;
    binmode $pipe;
    my $response=do { local $/; <$pipe> };
    close $pipe or die "CGI failed";
    return split /\r\n\r\n/, $response, 2;
}
my ($header,$body)=request(3);
like $body,qr/REQUIRES X16 LOADER 4/,'v3 gets actionable upgrade page';
unlike $header,qr/X-PETSGI-Launch/,'v3 never executes large PRG';
($header,$body)=request(4);
like $header,qr/X-PETSGI-Launch: basic-stub/i,'v4 receives standalone launch header';
like $header,qr/Content-Length: 35006/i,'exact binary length';
is sha256_hex($body),$hash,'v4 returns entire PRG unaltered';
write_file("$root/$hash.prg",substr($program,0,-1)."\0");
($header,$body)=request(4);
like $body,qr/VERIFIED PRG IS UNAVAILABLE/,'digest mismatch cannot launch';
done_testing;
