use strict;
use warnings;
use Config;
use File::Temp qw(tempdir tempfile);
use IPC::Open3;
use Symbol qw(gensym);
use JSON::PP qw(decode_json);
use Digest::SHA qw(sha256_hex);
use Test::More;
use PETSGI::Binding::Meatloaf;
use PETSGI::Application;
use PETSGI::Target::X16;
use PETSGI::App::Conference;
use PETSGI::Test::Meatloaf;
use PETSGI::Page qw(page text);

my $dir = tempdir(CLEANUP => 1);
my $echo = 'cgi-bin/x16/meatloaf/echo.cgi';
my $script = 'examples/meatloaf.cgi';
my $conference = 'cgi-bin/x16/meatloaf/conference.cgi';
my $raw = "\x01\x08\x00\xff\x80\r\nA";
sub cgi_request {
    my ($file, $method, $path, $query, $body, %override) = @_;
    $body //= '';
    my ($in, $name) = tempfile(DIR => $dir);
    binmode $in;
    print {$in} $body;
    seek $in, 0, 0 or die $!;
    local %ENV = (%ENV,
        PERL5LIB => join($Config{path_sep}, 'lib', grep {defined && length} $ENV{PERL5LIB}),
        GATEWAY_INTERFACE => 'CGI/1.1', SERVER_PROTOCOL => 'HTTP/1.1',
        SERVER_NAME => 'example.test', HTTP_HOST => 'example.test',
        REMOTE_ADDR => '127.0.0.1', HTTP_ACCEPT => '*/*',
        HTTP_USER_AGENT => 'MEATLOAF/TEST', REQUEST_METHOD => $method,
        SCRIPT_NAME => "/$file", PATH_INFO => $path,
        QUERY_STRING => $query, REQUEST_URI => "/$file$path?$query",
        CONTENT_TYPE => 'application/octet-stream', CONTENT_LENGTH => length($body),
        PETSGI_ROOT => $dir, PETSGI_BASE_PATH => "/$file",
        %override,
    );
    my $out = gensym;
    my $pid = open3('<&'.fileno($in), $out, '>&STDERR', $^X, $file);
    binmode $out;
    my $response = do { local $/; <$out> };
    close $out;
    waitpid($pid, 0);
    die "CGI $file failed: $?" if $?;
    my ($headers, $bytes) = split /\r\n\r\n/, $response, 2;
    $bytes //= '';
    my ($status) = $headers =~ /^Status: (\d+)/m;
    return ($status, $headers, $bytes);
}

for my $method (qw(GET POST PUT)) {
    my $payload = $method eq 'GET' ? '' : $raw;
    my ($status, $headers, $bytes) = cgi_request(
        $echo, $method, '/probe', 'p=abc%20def', $payload,
        HTTP_X_PETSGI_PROBE => 'test-17', HTTP_AUTHORIZATION => 'Basic SECRET',
        HTTP_COOKIE => 'private=secret'
    );
    is $status, 200, "$method echo";
    like $headers, qr/Cache-Control: no-store/i, 'diagnostic cannot be cached';
    my $doc = decode_json($bytes);
    is $doc->{method}, $method, 'method preserved';
    is $doc->{path}, '/probe', 'path preserved';
    is $doc->{query}, 'p=abc%20def', 'raw query preserved';
    is $doc->{headers}{'x-petsgi-probe'}, 'test-17', 'selected header';
    is $doc->{headers}{'content-type'}, 'application/octet-stream', 'CGI content type';
    is $doc->{length}, length($payload), 'byte length';
    is $doc->{hex}, unpack('H*', $payload), 'exact binary octets';
    is $doc->{sha256}, sha256_hex($payload), 'body digest';
    unlike $bytes, qr/SECRET|private=secret/, 'credentials not reflected';
}
my ($hs,$hh,$hb) = cgi_request($echo,'HEAD','','','');
is $hs,200,'HEAD accepted';
is $hb,'','HEAD body suppressed';
like $hh,qr/Content-Length: [1-9]\d*/i,'HEAD metadata has length';
for my $spec (
    ['DELETE','','',405],
    ['GET','','wrong',400],
    ['POST','','X'x513,413],
    ['PUT','','X'x512,200],
) {
    my ($m,$q,$b,$expected)=@$spec;
    my ($code)=cgi_request($echo,$m,'',$q,$b);
    is $code,$expected,"echo $m length ".length($b);
}
my ($short) = cgi_request($echo,'POST','','','x',CONTENT_LENGTH=>3);
is $short,400,'truncated body refused';

# Exact wire semantics of the existing resource binding. Changes stay in
# a temporary filesystem; the private production databases are never opened.
for my $method (qw(POST PUT)) {
    my ($status) = cgi_request($script,$method,'/SAVE.PRG','',$raw);
    is $status,200,"$method raw write";
    my ($read,$h,$data)=cgi_request($script,'GET','/SAVE.PRG','','');
    is $read,200,'read after write';
    is $data,$raw,'raw file preserved including load address and NUL';
}
for my $method (qw(GET HEAD DELETE)) {
    for my $op (qw(create append update)) {
        my ($status)=cgi_request($script,$method,'/SAVE.PRG',"op=$op&file=SAVE.PRG&s=0&e=1",'');
        is $status,405,"$method cannot $op";
    }
}
my (undef,undef,$unchanged)=cgi_request($script,'GET','/SAVE.PRG','','');
is $unchanged,$raw,'no accidental writes after read/HEAD';
my ($dup)=cgi_request($script,'POST','/SAVE.PRG','op=create&op=append','x');
is $dup,400,'ambiguous explicit query rejected';
my ($short_write)=cgi_request($script,'POST','/SAVE.PRG','','x',CONTENT_LENGTH=>3);
is $short_write,400,'truncated file body refused';
my (undef,undef,$still_unchanged)=cgi_request($script,'GET','/SAVE.PRG','','');
is $still_unchanged,$raw,'malformed requests do not change file';
my ($forbidden_read)=cgi_request($script,'POST','/SAVE.PRG','op=read&file=SAVE.PRG','x');
is $forbidden_read,405,'write method cannot select a read';
my ($ro) = cgi_request($conference,'POST','/SAVE.PRG','',$raw);
is $ro,405,'public conference refuses file writes';

my $binding=PETSGI::Binding::Meatloaf->new(target=>'x16');
my $app=PETSGI::Application->new(target=>PETSGI::Target::X16->new);
my @written;
$app->view(name=>'HELLO.PRG', render=>sub {page {text 'HELLO FROM PERL'}});
$app->action(name=>'FORM.SEQ', write=>sub {
    my ($ctx,$body,$op)=@_;
    push @written, [$ctx->request->method,$op,$body];
});
my $mock=PETSGI::Test::Meatloaf->new(app=>$app,binding=>$binding);
my ($request,$response,$wire)=$mock->request(method=>'POST',path=>'/FORM.SEQ',body=>'name=HOLLY');
is $response->status,200,'registered application action accepts POST';
is_deeply \@written,[['POST','CREATE','name=HOLLY']],'action gets raw form payload';
$mock->request(method=>'HEAD',query=>{op=>'append',file=>'FORM.SEQ'});
is scalar(@written),1,'HEAD cannot run action';
my $view=$mock->load('/HELLO.PRG');
is unpack('v',$view),0x0801,'X16 application load address';
PETSGI::Target::X16::validate_prg($view,'basic',4);
# Direct executable short-code destination, preserved explicit listing.
my ($dc, $dh, $dp) = cgi_request($conference, 'GET', '', '', '');
is $dc, 200, 'conference root is an executable';
ok PETSGI::Target::X16::validate_prg($dp, 'basic', 4), 'conference root valid linked BASIC';
my (undef, undef, $named) = cgi_request($conference, 'GET', '/PCCDEMO.PRG', '', '');
is length($dp), length($named), 'root and named program have same length';
my ($disk, $diskeh, $diskb) = cgi_request($conference, 'GET', '/DISK/', '', '');
is $disk, 200, 'legacy directory via explicit /DISK/';
like $diskeh, qr/index[.]prg/i, 'directory disposition';
is unpack('v', $diskb), 0x0401, 'directory wire header distinct from executable';
my (undef, undef, $hello) = cgi_request($conference, 'GET', '/DISK/HELLO.PRG', '', '');
ok PETSGI::Target::X16::validate_prg($hello, 'basic', 4), 'mounted directory resource still works';
my ($qdir, $qh, $qb) = cgi_request($conference, 'GET', '', 'op=directory', '');
is $qdir, 200, 'explicit directory query retained';
is unpack('v', $qb), 0x0401, 'explicit directory query gives directory';

done_testing;
