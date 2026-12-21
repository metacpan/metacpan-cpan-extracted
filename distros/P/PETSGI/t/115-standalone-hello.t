use strict;
use warnings;
use Test::More;
use Cwd qw(abs_path);
use Config;
use PETSGI::Target::X16;

my $packed=$ENV{PETSGI_TEST_PACKED};
my @cases=([abs_path('examples/hello.cgi'),0]);
if (defined $packed) {
    die "PETSGI_TEST_PACKED file not found" unless -f $packed;
    push @cases,[abs_path($packed),1];
}
sub request {
    my ($file,$isolated,$method,$accept,$query,%extra)=@_;
    local %ENV=(
        REQUEST_METHOD=>$method, GATEWAY_INTERFACE=>'CGI/1.1',
        SERVER_PROTOCOL=>'HTTP/1.1',SERVER_NAME=>'example.test',
        HTTP_HOST=>'example.test', SCRIPT_NAME=>'/retro/cgi-bin/hello.cgi',
        REQUEST_URI=>'/retro/cgi-bin/hello.cgi'.($query?"?$query":''),
        QUERY_STRING=>$query, PATH_INFO=>'', HTTP_ACCEPT=>$accept,
        REMOTE_ADDR=>'127.0.0.1', CONTENT_LENGTH=>0, %extra,
    );
    # The packed case uses only the interpreter's standard private and
    # architecture libraries. No PERL5LIB, vendor, or site paths.
    my @cmd=$isolated ? ($^X,'-MConfig','-e',
        'BEGIN { @INC=($Config::Config{privlib},$Config::Config{archlib}); } my $file=shift; do $file; die $@ if $@; die $! if $! && !defined $INC{"PETSGI.pm"};',
        $file) : ($^X,'-Ilib',$file);
    open my $fh,'-|',@cmd or die $!;
    binmode $fh;my $raw=do { local $/; <$fh> };
    ok close($fh), "$method CGI subprocess completed";
    my ($h,$b)=split /\r\n\r\n/,$raw,2;
    return ($h,$b//'');
}
my $original;
for my $entry (@cases) {
    my ($file,$isolated)=@$entry;
    subtest($isolated?'packed and core-only Perl':'unpacked example',sub {
        my ($h,$prg)=request($file,$isolated,'GET','application/octet-stream','');
        like $h,qr/Status: 200\b/i,'native status';
        like $h,qr/Content-Type: application\/octet-stream/i,'native response';
        like $h,qr/Content-Length: @{[length($prg)]}\b/i,'correct length';
        ok eval { PETSGI::Target::X16::validate_prg($prg,'basic',4) },'valid BASIC';
        like $prg,qr/HELLO FROM YOUR OWN WEB HOST!/,'greeting';
        if ($isolated) {is $prg,$original,'matches unpacked source exactly'} else {$original=$prg}
        my ($head,$empty)=request($file,$isolated,'HEAD','application/octet-stream','');
        is $empty,'','HEAD no body';
        like $head,qr/Content-Length: @{[length($prg)]}\b/i,'matching HEAD length';
        my ($htmlh,$html)=request($file,$isolated,'GET','text/html','');
        like $htmlh,qr/Content-Type: text\/html/i,'browser mode';
        like $html,qr/Run connection check/,'checker available';
        like $html,qr/Download HELLO.PRG/,'native download';
        unlike $html,qr/89\.40\.31\.51|ML:X16HELLO/,'no demo routing dependencies';
        like $html,qr{petsgi\.org/downloads/standalone/hello\.cgi},'published source download';
        my (undef,$explicit)=request($file,$isolated,'GET','*/*','setup=1');
        is $explicit,$html,'explicit browser setup URL';
        my (undef,$download)=request($file,$isolated,'GET','text/html','download=1');
        is $download,$prg,'explicit download gets binary';
        my ($post)=request($file,$isolated,'POST','*/*','');
        like $post,qr/Status: 405\b/i,'no write operation';
        done_testing;
    });
}
done_testing;
