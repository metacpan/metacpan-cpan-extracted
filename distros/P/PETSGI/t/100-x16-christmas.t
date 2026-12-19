use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use JSON::PP qw(encode_json);
use Digest::SHA qw(sha256_hex);
use PETSGI::Page qw(page text theme heading rule status cursor_menu item go back);
use PETSGI::Target::X16 ();
use PETSGI::Target::X16::Music ();
use PETSGI::App::X16Package ();

my $p=page {
    theme 'christmas'; heading 'HELLO'; rule; status 'READY'; text 'Plain text';
    cursor_menu({},item(label=>'Back',to=>back(page=>'menu')));
};
is_deeply $p->{lines},['HELLO','-' x 36,'READY','Plain text'],'monochrome text remains usable';
is_deeply $p->{line_roles},{0=>'heading',1=>'rule',2=>'status'},'presentation is optional metadata';
ok !eval { page {theme 'unknown'} },'reject unrecognized theme';
my $themed=PETSGI::Target::X16::render($p);
ok PETSGI::Target::X16::validate_prg($themed,'basic',4),'valid themed PRG';
like $themed,qr/\xce\x86/,'SCREEN token';
like $themed,qr/\xce\x8d/,'COLOR token';
like $themed,qr/MERRY CHRISTMAS/,'theme decoration';
my $classic=PETSGI::Target::X16::render({%$p,theme=>'classic'});
unlike $classic,qr/\xce\x86/,'classic is unchanged';
my $song=PETSGI::Target::X16::Music::render(title=>'JINGLE BELLS',back=>'menu',phrases=>['T144 O4 L8 E E E4']);
ok PETSGI::Target::X16::validate_prg($song,'basic',4),'music is linked tokenized BASIC';
like $song,qr/\xce\xaa/,'native PSGPLAY token';
like $song,qr/\xce\xa7\s*0,128/,'triangle waveform for a gentler timbre';
ok !eval { PETSGI::Target::X16::Music::render(title=>'x',back=>'menu',phrases=>['"bad"']) },'reject invalid music data';

is_deeply PETSGI::Target::X16::Music::score(120,'C4 F+4 B4:2'),[[65,15],[71,15],[76,30]],'score converts pitches and eighth note durations';
ok !eval { PETSGI::Target::X16::Music::score(120,'G9') },'score rejects invalid pitches';
my $root=tempdir(CLEANUP=>1);
mkdir "$root/pinball" or die $!;
mkdir "$root/catalog" or die $!;
sub put {
    my ($path,$body)=@_;
    open my $fh,'>:raw',$path or die $!;
    print {$fh} $body;
    close $fh or die $!;
}
my $prg=pack('vvv',0x0801,0x080b,10)."\x9e2061\0\0\0\x60";
my $data="\x00\xff\x9e\0abc";
my @files=map { my ($name,$v)=@$_; my $sha=sha256_hex($v);
    put("$root/pinball/$sha",$v); {name=>$name,size=>length($v),sha256=>$sha} }
    ['DEMO.PRG',$prg],['ASSET.BIN',$data];
my $m={label=>'Demo',folder=>'XMAS-DEMO',entry=>'DEMO.PRG',files=>\@files};
put("$root/pinball/manifest.json",encode_json($m));
put("$root/catalog/index.json",'[]');
my $manifest=PETSGI::App::X16Package::manifest("$root/pinball");
my $prefix='p_pb_'.$manifest->{snapshot};
my %pages=PETSGI::App::X16Package::pages("$root/pinball",'pb','menu');
my $asset=$pages{$prefix.'_1'}->()->{asset};
my $startup=$pages{$prefix.'_run'}->()->{basic_stub};
is $$asset,$data,'exact opaque asset bytes';
is $$startup,$prg,'exact standalone PRG';
my $install=$pages{'install-pb'}->();
my $installer=$$install;
ok PETSGI::Target::X16::validate_prg($installer,'basic',4),'installer is bounded BASIC';
like $installer,qr/\Q$prefix\E/,'snapshot token in installer';
unlike $installer,qr/\Q$prefix\E_1/,'filename DATA omits repeated request tokens';
like $installer,qr/PLEASE WAIT/,'installation explains the wait';
unlike $installer,qr/https?:\/\//,'no arbitrary upstream URL';
sub request {
    my ($page,$loader)=@_;
    local %ENV=(%ENV,REQUEST_METHOD=>'GET',QUERY_STRING=>"page=$page",
        GATEWAY_INTERFACE=>'CGI/1.1',SERVER_PROTOCOL=>'HTTP/1.0',
        HTTP_X_PETSGI_LOADER=>$loader,PETSGI_CHRISTMAS_ROOT=>$root,
        PETSGI_X16FILES_ROOT=>"$root/catalog");
    open my $pipe,'-|',$^X,'cgi-bin/x16/serialcard/christmas.cgi' or die $!;
    binmode $pipe;
    my $response=do {local $/; <$pipe>};
    close $pipe or die 'CGI failed';
    return split /\r\n\r\n/,$response,2;
}
my ($h,$b)=request('menu',4);
like $b,qr/WELCOME TO THE CHRISTMAS NETWORK/,'home page generated';
($h,$b)=request('jingle',4);
like $b,qr/\xce\xa5/,'CGI serves explicit PSG notes';
unlike $b,qr/\xce\xaa/,'CGI does not call WAI-based PSGPLAY';
($h,$b)=request('carol-song',4);
like $b,qr/PLAYING CAROL OF THE BELLS/,'second native melody';
like $b,qr/\xce\xa7\s*0,128/,'Carol uses triangle waveform';
($h,$b)=request('nativity',4);
like $b,qr/LUKE 2:1-20/,'Nativity retained';
($h,$b)=request('about',4);
unlike $b,qr/CATHOLIC SOCIAL TEACHING/i,'about page contains no theme guidance';

($h,$b)=request('install-pb',4);
is $b,$installer,'CGI serves same generated installer';
($h,$b)=request("a_".$prefix."_1",4);
like $h,qr/X-PETSGI-Launch: asset/i,'asset response type';
is $b,$data,'CGI delivers asset unchanged';
($h,$b)=request($prefix.'_run',4);
like $h,qr/X-PETSGI-Launch: basic-stub/i,'standalone response type';
is $b,$prg,'CGI delivers startup unchanged';
($h,$b)=request('menu',3);
like $h,qr/400/,'older loader rejected';
put("$root/pinball/$files[1]{sha256}",'bad');
ok !eval { $pages{$prefix.'_1'}->() },'corrupt cached file rejected';
$m->{files}[1]{name}='../ESCAPE';
put("$root/pinball/manifest.json",encode_json($m));
ok !eval { PETSGI::App::X16Package::manifest("$root/pinball") },'unsafe manifest rejected';
done_testing;
