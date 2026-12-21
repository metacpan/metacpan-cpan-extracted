use strict;
use warnings;
use Config;
use File::Temp qw(tempdir tempfile);
use IPC::Open3;
use Symbol qw(gensym);
use Test::More;
BEGIN {
    eval { require DBI; require DBD::SQLite; 1 } or plan skip_all => 'SQLite optional';
    plan skip_all => 'Forms require /dev/urandom' unless -r '/dev/urandom';
}
use PETSGI::App::Santa;
use PETSGI::App::Guestbook;
use PETSGI::Target::X16;
my $dir=tempdir(CLEANUP=>1);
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

my $s=PETSGI::App::Santa->new(db=>"$dir/santa.sqlite");
$s->initialize;
my $g=PETSGI::App::Guestbook->new(db=>"$dir/guestbook.sqlite");
$g->initialize;
my %base=(PETSGI_SANTA_DB=>"$dir/santa.sqlite",PETSGI_GUESTBOOK_DB=>"$dir/guestbook.sqlite",
    CONTENT_TYPE=>'application/x-www-form-urlencoded');
sub request {
    my ($app,$transport,$method,$query,$body,%extra)=@_;
    return cgi_request("cgi-bin/x16/$transport/$app.cgi",$method,'',$query,$body,
        %base,PETSGI_MEATLOAF_URL=>"http://example.test/cgi-bin/x16/meatloaf/$app.cgi",
        ($transport eq 'serialcard' ? (HTTP_X_PETSGI_LOADER=>4,HTTP_X_PETSGI_FORMS=>1) : ()),
        HTTP_USER_AGENT=>'MEATLOAF/TEST',%extra);
}
sub valid_prg {
    my ($code,$headers,$prg,$label)=@_;
    is $code,200,$label;
    like $headers,qr/Cache-Control: no-store/i,'uncached';
    ok eval { PETSGI::Target::X16::validate_prg($prg,'basic',5) },'linked BASIC PRG';
}
for my $app (qw(santa guestbook)) {
    my ($unconfigured,undef,$message)=request($app,'meatloaf','GET','','',PETSGI_MEATLOAF_URL=>'');
    is $unconfigured,503,'no default public follow-up URL';
    like $message,qr/needs its private database and canonical URL configured/,'helpful configuration response';
    my ($missing_db)=request($app,'meatloaf','GET','','',PETSGI_SANTA_DB=>'',PETSGI_GUESTBOOK_DB=>'');
    is $missing_db,503,'private database required';
    my ($invalid)=request($app,'meatloaf','GET','','',PETSGI_MEATLOAF_URL=>'http://example.test/unsafe?url=bad');
    is $invalid,503,'invalid URL rejected before reading or mutation';
    my @r=request($app,'meatloaf','GET','unit=8','');
    valid_prg(@r,"$app GET");
    like $r[2],qr/\?UNIT=8&PAGE=/,'selected device carried in navigation URL';
    for my $query ('unit=7','unit=8&unit=10','page=menu&page=menu') {
        my ($status)=request($app,'meatloaf','GET',$query,'');
        is $status,400,"reject $query";
    }
    my ($head,undef,$empty)=request($app,'meatloaf','HEAD','page=menu','');
    is $head,200,'HEAD read';
    is $empty,'','HEAD no body';
    my ($put)=request($app,'meatloaf','PUT','page=menu','bad');
    is $put,405,'PUT not a form operation';
    my ($bad)=request($app,'meatloaf','POST','page=menu','x=1&x=2');
    is $bad,400,'duplicate fields rejected';
}
my $sform=$s->get('add_1');
my $sbody=join '&',map {"$_=".$sform->{form}{submit}{hidden}{$_}} sort keys %{$sform->{form}{submit}{hidden}};
$sbody.='&name=IEC+TEST&toy1=TRAIN&toy2=BOOK';
valid_prg(request('santa','meatloaf','POST','page=save&unit=8',$sbody),'Santa POST');
is $s->{db}->selectrow_array('SELECT COUNT(*) FROM child'),1,'one shared child';
my @serial=request('santa','serialcard','GET','page=menu','');
is $serial[0],200,'serialcard sees shared DB';
like $serial[2],qr/IEC TEST/,'shared Santa record read by serialcard';
valid_prg(request('santa','meatloaf','POST','page=save&unit=8',$sbody),'Santa replay');
is $s->{db}->selectrow_array('SELECT COUNT(*) FROM child'),1,'Santa replay idempotent';
my $gform=$g->get('sign_1');
my $gbody=join '&',map {"$_=".$gform->{form}{submit}{hidden}{$_}} sort keys %{$gform->{form}{submit}{hidden}};
$gbody.='&alias=IEC+TEST&message1=MERRY+CHRISTMAS&message2=HELLO';
valid_prg(request('guestbook','meatloaf','POST','page=sign',$gbody),'Guestbook POST');
is $g->{db}->selectrow_array('SELECT COUNT(*) FROM entry'),1,'one shared greeting';
@serial=request('guestbook','serialcard','GET','page=menu','');
is $serial[0],200,'serialcard sees guestbook DB';
like $serial[2],qr/IEC TEST/,'shared greeting read by serialcard';
valid_prg(request('guestbook','meatloaf','POST','page=sign',$gbody),'Guestbook replay');
is $g->{db}->selectrow_array('SELECT COUNT(*) FROM entry'),1,'Guestbook replay idempotent';
# Reverse visibility and mixed-transport review/edit sequence.
my $id=$s->{db}->selectrow_array('SELECT id FROM child');
sub hidden_body {
    my ($d)=@_;
    my $h=$d->{form}{submit}{hidden};
    return join '&',map {"$_=$h->{$_}"} sort keys %$h;
}
my $stale=hidden_body($s->get("edit_${id}_1")).'&name=STALE&toy1=TRAIN&toy2=BOOK';
my $c1=hidden_body($s->get("check_${id}_1"));
valid_prg(request('santa','serialcard','POST','page=check',$c1),'serialcard first review');
is $s->child($id)->{checks},1,'first review shared';
my @meat=request('santa','meatloaf','GET',"page=child_${id}_1",'');
like $meat[2],qr/CHECK 1 \[X\]/,'Meatloaf sees serial review';
my $c2=hidden_body($s->get("check_${id}_1"));
valid_prg(request('santa','meatloaf','POST','page=check',$c2),'Meatloaf second review');
is $s->child($id)->{checks},2,'two reviews share one record';
my @stale=request('santa','meatloaf','POST','page=save',$stale);
like $stale[2],qr/LETTER CHANGED/,'stale form rejected after other transport review';
is $s->child($id)->{name},'IEC TEST','stale form did not overwrite';
my $edit=hidden_body($s->get("edit_${id}_1")).'&name=IEC+TEST&toy1=CAR&toy2=BOOK';
valid_prg(request('santa','serialcard','POST','page=save',$edit),'serialcard edit');
is $s->child($id)->{checks},0,'edit resets both checks';
@meat=request('santa','meatloaf','GET',"page=child_${id}_1",'');
like $meat[2],qr/CAR/,'Meatloaf sees edit from serialcard';
my $second=hidden_body($g->get('sign_1')).'&alias=SERIAL+VISITOR&message1=HAPPY+CHRISTMAS&message2=';
valid_prg(request('guestbook','serialcard','POST','page=sign',$second),'serialcard sign');
@meat=request('guestbook','meatloaf','GET','page=menu','');
like $meat[2],qr/SERIAL VISITOR/,'Meatloaf sees serialcard guestbook entry';
is $g->{db}->selectrow_array('SELECT COUNT(*) FROM entry'),2,'two entries in one DB';
done_testing;
