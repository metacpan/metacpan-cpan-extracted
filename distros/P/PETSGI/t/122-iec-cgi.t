use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir tempfile);
use IPC::Open3;
use Symbol qw(gensym);
use Digest::SHA qw(sha256_hex);
BEGIN { eval { require DBI; require DBD::SQLite; 1 } or plan skip_all=>'SQLite optional' }
use PETSGI::App::Santa;
use PETSGI::App::Guestbook;
my $tmp=tempdir(CLEANUP=>1);
my $s=PETSGI::App::Santa->new(db=>"$tmp/s.sqlite");$s->initialize;$s->seed;
my $g=PETSGI::App::Guestbook->new(db=>"$tmp/g.sqlite");$g->initialize;
sub call_cgi {
    my ($target,$kind,$method,$path,$raw,%other)=@_;
    $raw//='';
    my ($fh,$file)=tempfile(DIR=>$tmp);
    binmode $fh;print {$fh} $raw;seek $fh,0,0;
    my $script="cgi-bin/$target/meatloaf/$kind.cgi";
    local %ENV=(%ENV,REQUEST_METHOD=>$method,QUERY_STRING=>'',PATH_INFO=>$path,
        REQUEST_URI=>"/$script$path",SCRIPT_NAME=>"/$script",REMOTE_ADDR=>'127.0.0.1',
        HTTP_ACCEPT=>'*/*',HTTP_RANGE=>'',HTTP_IF_RANGE=>'',CONTENT_LENGTH=>length($raw),
        CONTENT_TYPE=>'application/octet-stream',PETSGI_IEC_CACHE=>$tmp,
        PETSGI_SANTA_DB=>"$tmp/s.sqlite",PETSGI_GUESTBOOK_DB=>"$tmp/g.sqlite",
        PETSGI_MEATLOAF_URL=>"http://example.test/$script",%other);
    my $out=gensym;
    my $pid=open3('<&'.fileno($fh),$out,'>&STDERR',$^X,$script);
    binmode $out;my $result=do {local $/;<$out>};close $out;waitpid($pid,0);
    die "CGI failed: $?" if $?;
    my ($header,$body)=split /\r\n\r\n/,$result,2;
    my ($status)=$header=~/^Status: (\d+)/m;
    $status //= 200 if $header =~ /^Content-Type:/mi;
    return ($status,$header,$body//'');
}
# Use the form's own hidden fields and receipt prefix. HTTP full mode
# converts the uppercase PETSCII command to lowercase and removes the CR.
sub native_form {
    my ($target,$kind,$page,$action)=@_;
    my ($status,undef,$prg)=call_cgi($target,$kind,'GET',"/p_${page}_abcdef123456.prg",'');
    is $status,200,"$target $page form";
    is unpack('v',$prg),$target eq 'c64'?0x0801:0x1c01,'correct load address';
    my ($nonce)=$prg=~/"\Q$action\E,([0-9A-F]{24})"/;
    ok $nonce,"$action hidden fields and nonce" or return;
    my $prefix=substr($nonce,0,12);
    like $prg,qr/"R_\Q$prefix\E\.PRG"/,'receipt matches form';
    # Tokenized OPEN, PRINT#, GET# and CLOSE must occur in this order.
    # Closing immediately after S would discard the queued HTTP request.
    like $prg,qr/\x9f\s*2,U,2,Z\$.*?\x98\s*2,"M POST".*?\x98\s*2,"B ";P\$.*?\x98\s*2,"S".*?\x98\s*2,"STATUS".*?\xa1#2,.*?\xa0\s*2/s,
        'full HTTP POST, body, S, STATUS and read before close';
    return (lc("$action,$nonce"),lc("/R_$prefix.PRG"),lc($prefix));
}

sub check_receipt {
    my ($target,$kind,$path,$saved,$name)=@_;
    # HEAD then ranged GETs, with no un-ranged GET to refresh the cache.
    # A negative receipt fetched before POST must not hide a later commit.
    my ($code,$header,$empty)=call_cgi($target,$kind,'HEAD',$path,'');
    is $code,200,'receipt HEAD';
    is $empty,'','receipt HEAD has no payload';
    my ($size)=$header=~/^Content-Length: (\d+)/mi;
    my ($etag)=$header=~/^ETag: "([a-f0-9]{64})"/mi;
    ok $size && $size>256 && $etag,'receipt size and entity tag' or return;
    my $prg='';
    for my $pair ([0,255],[256,$size-1]) {
        my ($lo,$hi)=@$pair;
        my ($part,$h,$bytes)=call_cgi($target,$kind,'GET',$path,'',HTTP_RANGE=>"bytes=$lo-$hi");
        is $part,206,'receipt partial response';
        like $h,qr{^Content-Range: bytes $lo-$hi/$size\b}mi,'receipt byte bounds';
        $prg.=$bytes;
    }
    is sha256_hex($prg),$etag,'receipt matches the HEAD snapshot';
    is unpack('v',$prg),$target eq 'c64'?0x0801:0x1c01,'receipt is native PRG';
    if ($saved) {
        like $prg,qr/SAVED SUCCESSFULLY\./,'confirmed receipt';
        unlike $prg,qr/NO SAVE RECEIPT/,'negative cache no longer visible';
        like $prg,qr/\Q$name\E/,'correct record returned';
    } else {
        like $prg,qr/NO SAVE RECEIPT/,'no premature receipt';
        unlike $prg,qr/SAVED SUCCESSFULLY/,'no false success';
    }
}

for my $target (qw(c64 c128)) {
    my ($status,$h,$body)=call_cgi($target,'guestbook','GET','','');
    is $status,200,'root retrieval';
    my ($head,$hh,$empty)=call_cgi($target,'guestbook','HEAD','','');
    is $head,200,'HEAD';is $empty,'','no HEAD body';
    like $hh,qr/Content-Length: @{[length($body)]}\b/,'HEAD exact full size';
    my $combined='';
    for (my $i=0;$i<length($body);$i+=256) {
        my ($p,$ph,$piece)=call_cgi($target,'guestbook','GET','','',HTTP_RANGE=>"bytes=$i-".($i+255));
        is $p,206,'partial response';$combined.=$piece;
    }
    is $combined,$body,'same snapshot across split GETs';
    my ($html,undef,$markup)=call_cgi($target,'guestbook','GET','','',HTTP_ACCEPT=>'text/html');
    is $html,200,'browser';like $markup,qr/Powered by Perl PETSGI/,'browser view';
    subtest "$target guestbook HTTP writes" => sub {
        my ($base,$path,$prefix)=native_form($target,'guestbook','sign_1','SIGN,1');
        my $payload="$base,test $target,hello,world";
        my $before=$g->listing(1)->{total};
        for my $method (qw(GET HEAD)) {
            my ($forbidden)=call_cgi($target,'guestbook',$method,'/write.seq',$payload);
            is $forbidden,405,"$method cannot write";
        }
        for my $bad ('', 'x'x161, "$payload\n", "$payload,extra") {
            is +(call_cgi($target,'guestbook','POST','/write.seq',$bad))[0],400,'malformed body rejected';
        }
        is +(call_cgi($target,'guestbook','POST',$path,$payload))[0],405,'receipt is read-only';
        is +(call_cgi($target,'guestbook','POST','/write.seq',$payload,QUERY_STRING=>'download=1'))[0],
            405,'write with download query rejected';
        check_receipt($target,'guestbook',$path,0);
        is $g->listing(1)->{total},$before,'denied writes and lookups leave database untouched';
        is +(call_cgi($target,'guestbook','POST','/write.seq',$payload))[0],200,'lowercase sign accepted';
        check_receipt($target,'guestbook',$path,1,uc("test $target"));
        is +(call_cgi($target,'guestbook','PUT','/WRITE.SEQ',uc($payload)."\r"))[0],200,'legacy uppercase PUT and CR retry';
        is +(call_cgi($target,'guestbook','POST','/write.seq',"$base,test,changed,"))[0],409,'cannot reuse nonce for another greeting';
        is $g->listing(1)->{total},$before+1,'only one greeting';
        my $r=$g->entry($g->receipt_entry($prefix));
        is_deeply [@$r{qw(alias message1 message2 platform interface)}],
            [uc("test $target"),'HELLO','WORLD',$target,'meatloaf'],'normalized greeting and server-stamped origin';
    };

    subtest "$target Santa HTTP writes" => sub {
        my $before=$s->totals->{total};
        my ($base,$path,$prefix)=native_form($target,'santa','add_1','SAVE,0,0,1');
        my $payload="$base,holly $target,sled,";
        check_receipt($target,'santa',$path,0);
        is +(call_cgi($target,'santa','POST','/write.seq',$payload))[0],200,'lowercase letter with empty second toy';
        check_receipt($target,'santa',$path,1,uc("holly $target"));
        is +(call_cgi($target,'santa','POST','/write.seq',$payload))[0],200,'letter retry';
        is $s->totals->{total},$before+1,'only one new child';
        my $id=$s->receipt_child($prefix);
        ok $id,'letter receipt resolves' or return;
        my ($stale,undef,$stale_prefix)=native_form($target,'santa',"edit_${id}_1","SAVE,$id,1,1");
        for my $step (1,2) {
            my ($check,undef,$check_prefix)=native_form($target,'santa',"check_${id}_1","CHECK,$id,$step,1");
            is +(call_cgi($target,'santa','POST','/write.seq',$check))[0],200,"check $step accepted";
            is +(call_cgi($target,'santa','POST','/write.seq',$check))[0],200,"check $step retry";
            is $s->receipt_child($check_prefix),$id,"check $step receipt resolves";
            is $s->child($id)->{checks},$step,'retry does not advance a check';
        }
        is +(call_cgi($target,'santa','POST','/write.seq',"$stale,holly $target,bag,ball"))[0],409,'stale revision rejected';
        ok !$s->receipt_child($stale_prefix),'no receipt for rejected edit';
        my ($edit,undef,$edit_prefix)=native_form($target,'santa',"edit_${id}_1","SAVE,$id,3,1");
        is +(call_cgi($target,'santa','POST','/write.seq',"$edit,holly $target,train,book"))[0],200,'current edit succeeds';
        is $s->receipt_child($edit_prefix),$id,'edit receipt resolves';
        my $child=$s->child($id);
        is_deeply [@$child{qw(name toy1 toy2 checks rev)}],[uc("holly $target"),'TRAIN','BOOK',0,4],
            'edit normalizes fields and resets checks once';
    };
}
for my $kind (qw(santa guestbook)) {
    my ($status,$h,$body)=call_cgi('c128',$kind,'GET','/CACHE.PRG','');
    is $status,200,"$kind optional native cache";
    is unpack('v',$body),0x1c01,'native address';
    like $body,qr/OPTIONAL 1764 CACHE/,'consent before cache';
    my ($head,$hh,$none)=call_cgi('c128',$kind,'HEAD','/CACHE.PRG','');
    is $head,200,'cache HEAD';is $none,'','empty HEAD';
    my $combined='';
    for (my $i=0;$i<length($body);$i+=1024) {
        my ($part,undef,$piece)=call_cgi('c128',$kind,'GET','/CACHE.PRG','',HTTP_RANGE=>"bytes=$i-".($i+1023));
        is $part,206,'range';$combined.=$piece;
    }
    is $combined,$body,'cache range reassembly exact';
    my ($next,undef,$screen)=call_cgi('c128',$kind,'GET','/C_LIST_1_abcdef123456.PRG','');
    is $next,200,'cache handoff route';
    like $screen,qr/ABCDEF123456/,'incoming tag present';
    my ($normal,undef,$old)=call_cgi('c128',$kind,'GET','','');
    is $normal,200,'ordinary root';unlike $old,qr/OPTIONAL 1764 CACHE/,'normal flow is unchanged';
    my ($bad)=call_cgi('c64',$kind,'GET','/CACHE.PRG','');
    is $bad,404,'not supported in C64/GO64';
    ($bad)=call_cgi('c64',$kind,'GET','/C_LIST_1_abcdef123456.PRG','');
    is $bad,404,'no C64 handoff';
    ($bad)=call_cgi('c128',$kind,'POST','/CACHE.PRG','foo');
    is $bad,405,'cache cannot mutate server';
}
done_testing;
