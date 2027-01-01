use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir tempfile);
use IPC::Open3;
use Symbol qw(gensym);
use PETSGI::Binding::Ultimate;
use PETSGI::Response;

my $tmp = tempdir(CLEANUP => 1);
my ($sdb, $gdb) = ("$tmp/santa.db", "$tmp/guestbook.db");

# Exercise the actual driver, including header generation and binary stdout.
# Clear any production database paths even for deliberately invalid requests.
sub cgi {
    my ($target, $app, $method, $query, $input, %env) = @_;
    $input //= '';
    my $script = "cgi-bin/$target/ultimate/$app.cgi";
    my ($fh, $file) = tempfile(DIR => $tmp);
    binmode $fh;
    print {$fh} $input;
    seek $fh,0,0 or die $!;
    local %ENV = (%ENV, REQUEST_METHOD => $method, QUERY_STRING => $query, PATH_INFO => '',
        SCRIPT_NAME => "/$script", HTTP_RANGE => '', HTTP_X_PETSGI_LOADER => '',
        HTTP_ACCEPT => '*/*', CONTENT_TYPE => 'text/plain', CONTENT_LENGTH => length($input),
        %env, PETSGI_SANTA_DB => $sdb, PETSGI_GUESTBOOK_DB => $gdb);
    my $out = gensym;
    my $pid = open3('<&'.fileno($fh), $out, '>&STDERR', $^X, $script);
    binmode $out;
    my $raw = do { local $/; <$out> };
    close $out;
    waitpid($pid,0);
    die "$script failed: $?" if $?;
    my ($header, $body) = split /\r\n\r\n/, $raw, 2;
    my ($status) = $header =~ /^Status: (\d+)/m;
    my ($length) = $header =~ /^Content-Length: (\d+)/mi;
    my ($type) = $header =~ m{^Content-Type: ([^\r\n]+)}mi;
    die "incomplete CGI response from $script" unless $status && defined($length) && $type;
    die "unexpected headers: $header" if $header =~ /^(?:ETag|Content-Encoding|Location):/mi
        || $header !~ /^Cache-Control: no-store\r?$/mi || length($header)+4 >= 230;
    die "length mismatch: $header" if $method eq 'HEAD' ? length($body) : $length != length($body);
    die "bad data page" if $type eq 'text/plain' && $method ne 'HEAD'
        && ($body =~ /[^\x20-\x7e\n]/ || $body !~ /\n\z/ || length($body)>768);
    die "error format" if $status != 200 && ($type ne 'text/plain' ||
        ($method ne 'HEAD' && $body ne "ERROR|$status\n"));
    return ($status, $body, $type, $length);
}

sub fetch {
    my ($target, $app, $p) = @_;
    my ($status, $body, $type) = cgi($target, $app, 'GET', defined($p) ? "p=$p" : '');
    is $status,200,"$target $app ".($p//'root');
    is $type,'text/plain','plain ASCII';
    return $body;
}

for my $target (qw(c64 c64u)) {
    subtest "$target information and native reads" => sub {
        for my $app (qw(hello status conference diagnostics santa guestbook)) {
            my ($code, $html, $type) = cgi($target, $app, 'GET', '', '',
                HTTP_ACCEPT => 'text/html,*/*', HTTP_HOST => 'untrusted.invalid');
            is_deeply [$code, $type], [200, 'text/html'], "$app browser without SQLite";
            like $html,qr{href="/uci/$target/"},"$app machine guide";
            like $html,qr{href="/uci/"},"$app UCI guide";
            like $html,qr{href="/downloads/ultimate/PETSGI.PRG"},"$app program";
            my $prg = $app eq 'diagnostics' ? 'UCIDIAG' : uc $app;
            like $html,qr{href="/downloads/ultimate/$prg.PRG"},"$app direct launch";
            like $html,qr{href="/uci/$target/$app[?]p=1"},"$app native GET";
            unlike $html,qr/untrusted/,'Host ignored';
        }
        for my $app (qw(hello status conference diagnostics)) {
            my $b = fetch($target, $app);
            my ($title, @lines) = split /\n/, $b;
            like $title,qr/^TEXT\|[A-Z0-9 .?]+\|1\|[13]$/,'text header';
            ok @lines<=15 && !(grep {length($_)>36 || /[a-z|]/} @lines), 'fits native screen';
            like $b,qr/POWERED BY PERL PETSGI/,'credit';
            like $b,qr/\d{4}-\d\d-\d\d \d\d:\d\d:\d\d UTC/,'live UTC' if $app eq 'status';
            my ($head,$empty,undef,$n) = cgi($target,$app,'HEAD','');
            is_deeply [$head,$empty,$n], [200,'',length($b)], 'HEAD has correct size';
            is +(cgi($target,$app,'POST','','x'))[0],405,"$app read-only";
        }
        for my $p (2,3) {
            like fetch($target,'conference',$p),qr/^TEXT\|[^|]+\|$p\|3\n/,'conference navigation';
        }
        for my $size (257,895,4096) {
            my ($s,$b,$type) = cgi($target,'diagnostics','GET',"p=$size",'',HTTP_ACCEPT=>'text/html');
            is_deeply [$s,$type,length($b)], [200,'application/octet-stream',$size], 'binary probe';
            is $b,substr(pack('C*',0..255) x 16,0,$size),'exact repeating byte pattern';
        }
    };
}

for my $query ('p=0','p=01','p=-1','p=2&p=3','p=%31','q=1','p=12345','p=4097') {
    is +(cgi('c64','diagnostics','GET',$query))[0],400,"reject $query";
}
is +(cgi('c64','conference','GET','p=4'))[0],404,'no extra slides';
is +(cgi('c64','hello','GET','','',PATH_INFO=>'/foo'))[0],400,'no path selectors';
is +(cgi('c64','hello','GET','','',HTTP_ACCEPT=>'text/html;q=0,*/*'))[2],'text/plain','HTML declined';
is +(cgi('c64','guestbook','GET',''))[0],503,'unconfigured database fails closed';
ok !-e $gdb, 'no implicit database creation';
my $binding = PETSGI::Binding::Ultimate->new(target=>'c64',app=>'guestbook');
for my $bad ("INJECT|FIELD", "NEW\nROW", "DEL\x7f", 'A'x768) {
    my $response = PETSGI::Response->new(kind=>'rows',entries=>[[$bad]]);
    is $binding->encode_response($response)->{status},500,'malformed or too large record blocked';
}

subtest 'shared Santa and Guestbook with private databases' => sub {
    eval { require DBI; require DBD::SQLite; 1 } or plan skip_all => 'SQLite optional';
    require PETSGI::App::Santa;
    require PETSGI::App::Guestbook;
    my $s = PETSGI::App::Santa->new(db=>$sdb);
    $s->initialize;
    $s->seed;
    my $g = PETSGI::App::Guestbook->new(db=>$gdb);
    $g->initialize;
    is fetch('c64','guestbook',1),"LIST|1|1|0\n",'empty guestbook';
    like fetch('c64u','santa',2),qr/\ALIST\|2\|3\|30\n(?:[0-9]+\|[A-Z ]+\|[012]\n){12}\z/,'second page';
    like fetch('c64','santa','workshop'),qr/^TEXT\|SANTA'S WORKSHOP\|1\|1\nLETTERS: 30\n/,'workshop';

    my $badpost = 'SIGN,1,'.('a'x24).',NAME,HELLO,';
    for my $case (
        ['GET','p=nonce',200], ['HEAD','p=1',200], ['PUT','',405],
        ['POST','p=1',405], ['POST','',415,CONTENT_TYPE=>'application/json'],
        ['POST','',400,CONTENT_LENGTH=>159], ['GET','p=r123456789abc',400],
        ['GET','p=workshop',400], ['GET','p=d0',400], ['GET','p=d999',404],
        ['GET','p=1&platform=pet40',400], ['GET','p=2',404]
    ) {
        my ($method,$query,$status,@env) = @$case;
        is +(cgi('c64','guestbook',$method,$query,$badpost,@env))[0],$status,"$method $query";
    }
    for my $raw ('', 'X'x161, "$badpost\n", "$badpost,more", 'SIGN,1,abcd,A,B,') {
        is +(cgi('c64','guestbook','POST','',$raw))[0],length($raw)>160 ? 413 : 400, 'bad form';
    }
    is $g->listing(1)->{total},0,'no writes from rejected or read requests';
    for my $target (qw(c64 c64u)) {
        my $token = fetch($target,'guestbook','nonce');
        my ($nonce) = $token =~ /\ANONCE\|([a-f0-9]{24})\n\z/;
        ok $nonce,'fresh 96-bit token' or return;
        my $post = "SIGN,1,$nonce,TEST,HELLO,";
        is +(cgi($target,'guestbook','GET',"p=r$nonce"))[0],404,'uncommitted receipt absent';
        my ($code,$saved) = cgi($target,'guestbook','POST','',$post,HTTP_ACCEPT=>'text/html');
        is $code,200,'SIGN accepted';
        my ($id) = $saved =~ /\ASAVED\|(\d+)\n\z/;
        ok $id,'entry id' or return;
        is fetch($target,'guestbook',"r$nonce"),$saved,'check uncertain POST by receipt';
        is +(cgi($target,'guestbook','POST','',$post))[1],$saved,'retry same transaction';
        is +(cgi($target,'guestbook','POST','',$post.'NEW'))[0],409,'nonce conflict';
        my $origin = $target eq 'c64' ? 'C64 / ULTIMATE II+' : 'C64 ULTIMATE / UCI';
        like fetch('c64u','guestbook',"d$id"),
            qr/\AGUEST\|$id\|TEST\|HELLO\|\|\d{4}-\d\d-\d\d\|\Q$origin\E\n\z/,'correct origin on shared entry';
        is_deeply [@{$g->entry($id)}{qw(platform interface)}],[$target,'ultimate'],'origin selected by CGI';
    }
    is $g->listing(1)->{total},2,'one entry per machine';
    is PETSGI::App::Guestbook::origin_label({platform=>'c64u',interface=>'meatloaf'}),
        'C64 Ultimate / Meatloaf','C64U Meatloaf entries retain their origin';
    ok !eval { PETSGI::App::Guestbook->new(db=>$gdb,platform=>'x16',interface=>'ultimate') },
        'Ultimate limited to the two configured targets';
    like fetch('c64','guestbook',1),qr/\ALIST\|1\|1\|2\n2\|TEST\|\d{4}-\d\d-\d\d\n/,'newest first';

    my $nonce = '0123456789ab000000000001';
    my $save = "SAVE,0,0,1,$nonce,TEST,TRAIN,";
    my ($ok,$saved) = cgi('c64','santa','POST','',$save);
    is $ok,200,'Santa write';
    my ($id) = $saved =~ /\ASAVED\|(\d+)\n\z/;
    ok $id,'new child' or return;
    is +(cgi('c64','santa','POST','',$save))[1],$saved,'replay saved letter';
    is $s->totals->{total},31,'one new letter';
    is fetch('c64u','santa',"d$id"),"SANTA|$id|1|0|TEST|TRAIN|\n",'shared letter';
    my $missing = '0123456789ab000000000002';
    is +(cgi('c64u','santa','GET',"p=r$missing"))[0],404,'12-digit prefix alone never confirms a commit';
    for my $step (1,2) {
        my $n = sprintf('0123456789ab%012d',$step+1);
        my $check = "CHECK,$id,$step,1,$n";
        is +(cgi('c64u','santa','POST','',$check))[1],$saved,"check $step";
        is +(cgi('c64u','santa','POST','',$check))[1],$saved,'idempotent check';
        is $s->child($id)->{checks},$step,'one transition';
        is fetch('c64','santa',"r$n"),$saved,'full check token';
    }
    my $edit = 'e'x24;
    is +(cgi('c64','santa','POST','',"SAVE,$id,1,1,$edit,TEST,SLED,"))[0],409,'stale revision';
    is +(cgi('c64','santa','GET',"p=r$edit"))[0],404,'no receipt for conflict';
    is +(cgi('c64','santa','POST','',"SAVE,$id,3,1,$edit,TEST,SLED,"))[1],$saved,'edit current revision';
    is fetch('c64','santa',"d$id"),"SANTA|$id|4|0|TEST|SLED|\n",'edit resets both checks';
    is fetch('c64u','santa',"r$nonce"),$saved,'exact original receipt despite prefix collision';
};
done_testing;
