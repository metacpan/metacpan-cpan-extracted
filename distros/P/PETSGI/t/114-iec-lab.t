use strict;
use warnings;
use Config;
use File::Temp qw(tempdir tempfile);
use IPC::Open3;
use Symbol qw(gensym);
use Test::More;
use PETSGI::Target::IEC;

my $dir = tempdir(CLEANUP => 1);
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
    $status //= 200 if $headers =~ /^Content-Type:/mi;
    return ($status, $headers, $bytes);
}

my %address = (x16=>0x0801, vic20=>0x1001, c64=>0x0801, c64u=>0x0801, c128=>0x1c01);
sub check_prg {
    my ($bytes, $base, $label) = @_;
    is unpack('v', $bytes), $base, "$label address";
    my ($offset,$last,$lines)=(2,-1,0);
    while ($offset+2 <= length $bytes) {
        my $link=unpack('v',substr($bytes,$offset,2));
        last unless $link;
        my $next=$link-$base+2;
        ok $next >= $offset+6 && $next+2 <= length($bytes), "$label link" or last;
        my $line=unpack('v',substr($bytes,$offset+2,2));
        ok $line>$last && substr($bytes,$next-1,1) eq "\0", "$label line";
        ($offset,$last)=($next,$line);++$lines;
    }
    ok $lines>0 && $offset+2==length($bytes) && substr($bytes,$offset,2) eq "\0\0", "$label terminator";
    ok length($bytes)<2048, "$label small BASIC program";
}
for my $id (sort keys %address) {
    my $target=PETSGI::Target::IEC->new(id=>$id);
    is $target->id,$id,"$id distinct profile";
    for my $kind (qw(hello conference status diagnostics)) {
        next if $id eq 'x16' && $kind eq 'conference';
        my $file="cgi-bin/$id/meatloaf/$kind.cgi";
        my ($code,$h,$b)=cgi_request($file,'GET','','','');
        is $code,200,"$id/$kind GET";
        like $h,qr/Content-Type: application\/octet-stream/i,'native content type';
        like $h,qr/Cache-Control: no-store/i,'fresh response';
        check_prg($b,$address{$id},"$id/$kind");
        my ($hc,$hh,$hb)=cgi_request($file,'HEAD','','','');
        is $hc,200,'HEAD success';is $hb,'','no HEAD body';
        like $hh,qr/Content-Length: @{[length($b)]}\b/i,'HEAD correct length';
        my ($bc,$bh,$html)=cgi_request($file,'GET','','','',HTTP_ACCEPT=>'text/html');
        is $bc,200,'browser info';
        like $html,qr{/$id/meatloaf/index[.]html},'machine-specific guide';
        like $html,qr/Powered by Perl PETSGI/,'branding';
        my ($download,undef,$prg)=cgi_request($file,'GET','','download=1','',HTTP_ACCEPT=>'text/html');
        is $download,200,'explicit PRG download';
        is unpack('v',$prg),$address{$id},'download not HTML';
    }
    my $p="cgi-bin/$id/meatloaf/diagnostics.cgi";
    my ($r,undef,$raw)=cgi_request($p,'GET','/PROBE.SEQ','','');
    is $r,200,'probe read';is $raw,"PETSGI-OK\r",'fixed byte marker';
    for my $method (qw(POST PUT)) {
        my ($c,undef,$body)=cgi_request($p,$method,'/PROBE.SEQ','',"PETSGI-OK\r");
        is $c,200,'valid probe accepted';is $body,'','no persisted data or arbitrary echo';
        my ($invalid)=cgi_request($p,$method,'/PROBE.SEQ','','NOT THE MARKER');
        is $invalid,400,'invalid marker refused';
        my ($empty_file)=cgi_request($p,$method,'/PROBE.SEQ','op=create&file=','BAD');
        is $empty_file,400,'empty explicit file cannot bypass marker validation';
        my ($big)=cgi_request($p,$method,'/PROBE.SEQ','','X'x65);
        is $big,413,'oversize body rejected before app handling';
        my ($append)=cgi_request($p,$method,'/PROBE.SEQ','append=1','PETSGI-OK');
        is $append,405,'append not supported';
    }
    my ($write)=cgi_request($p,'POST','/DIAGNOSTICS.PRG','','PETSGI-OK');
    is $write,405,'program is read-only';
    my ($get)=cgi_request($p,'GET','/PROBE.SEQ','op=create&file=PROBE.SEQ','');
    is $get,405,'GET never writes';
    my (undef,undef,$again)=cgi_request($p,'GET','/PROBE.SEQ','','');
    is $again,$raw,'stateless marker unchanged';
}
done_testing;
