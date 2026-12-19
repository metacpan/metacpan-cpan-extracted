use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use MIME::Base64 qw(encode_base64);
BEGIN {
    eval { require DBI; require DBD::SQLite; 1 } or plan skip_all => 'SQLite optional';
    plan skip_all => 'Guestbook forms require /dev/urandom' unless -r '/dev/urandom';
}
use PETSGI::App::Guestbook;
use PETSGI::App::PETGuestbook;
use PETSGI::Binding::PETdiskMax;
use PETSGI::Target::PET40;
use PETSGI::Target::X16::Guestbook;
my $dir=tempdir(CLEANUP=>1);
my $db="$dir/book.sqlite";
my $shared=PETSGI::App::Guestbook->new(db=>$db);
$shared->initialize;
my $b=PETSGI::Binding::PETdiskMax->new;
my $app=PETSGI::App::PETGuestbook->new(db=>$db,target=>PETSGI::Target::PET40->new(default_device=>8));
sub read_page {
    my ($name)=@_;
    my $r=$app->call($b->normalize(query=>{file=>"$name.PRG"}));
    is $r->status,200,"$name readable";
    is unpack('v',substr($r->body,0,2)),0x0401,'PET BASIC load address';
    return $r->body;
}
sub put {
    my ($body,$query,$method)=@_;
    return $app->call($b->normalize(method=>$method||'PUT',query=>$query||{f=>'PETGUEST.SEQ',n=>1,b64=>1},body=>encode_base64($body,'')));
}
my $dir_res=$app->call($b->normalize(query=>{d=>1,p=>0}));
is $dir_res->status,200,'directory';
is_deeply [map {$_->name} @{$dir_res->entries}],['GUESTBOOK.PRG'],'only entry point listed';
my $empty=read_page('GUESTBOOK');
like $empty,qr/NO GREETINGS YET/,'empty state';
like $empty,qr/SIGN GUESTBOOK/,'sign control';
my $form=read_page('SIGN_1');
like $form,qr/PETGUEST,S,W/,'native sequential file';
my ($nonce)=$form =~ /SIGN,1,([A-F0-9]{24}),/;
ok $nonce,'96-bit nonce';
my $body="SIGN,1,$nonce,PET VISITOR,MERRY CHRISTMAS,FROM MY PET\r";
is put($body)->status,200,'sign through firmware PUT';
is $shared->get('menu')->{total},1,'shared record';
my $id=$shared->receipt_entry(lc substr($nonce,0,12));
ok $id,'PET receipt resolves';
is $shared->entry($id)->{message2},'FROM MY PET','all fields persist';
like read_page('R_'.substr($nonce,0,12)),qr/GREETING SAVED/,'receipt on PET';
like read_page("E_${id}_1"),qr/FROM MY PET/,'native detail';
like read_page('GUESTBOOK'),qr/PET VISITOR/,'native list contains visitor';
like PETSGI::Target::X16::Guestbook::render($shared->get('menu')),qr/PET VISITOR/,'X16 renderer sees PET greeting';
is put($body)->status,200,'retry accepted';
is $shared->get('menu')->{total},1,'retry does not duplicate';
is put("SIGN,1,$nonce,PET VISITOR,DIFFERENT,\r")->status,409,'nonce reuse with changed data rejected';
is put("SIGN,1,".('A'x24).",,HELLO,\r")->status,409,'required alias';
is put("SIGN,1,".('A'x24).",VISITOR,\"BASIC\",\r")->status,409,'disallowed characters';
is put("SIGN,1,".('A'x24).",VISITOR,".('B'x25).",\r")->status,409,'field cap';
is put('invalid')->status,400,'malformed body';
is put($body,{f=>'PETGUEST.SEQ',b64=>1})->status,405,'append prohibited';
is put($body,{op=>'create',f=>'PETGUEST.SEQ',b64=>1},'GET')->status,405,'GET mutation prohibited';
is $shared->get('menu')->{total},1,'rejected writes leave database unchanged';
my $n2='b'x24;
is put("SIGN,1,$n2,\xC1\xC2,HELLO,\r")->status,200,'high PETSCII uppercase normalized';
is $shared->entry($shared->receipt_entry(substr($n2,0,12)))->{alias},'AB','normalized alias';
for (1..7) {
    my $s=$shared->sign(1);
    my $res=$shared->mutate('sign',{%{$s->{form}{submit}{hidden}},alias=>'X16 VISITOR',message1=>'HELLO',message2=>''});
    is $res->{kind},'detail','X16 sign';
}
like read_page('GUESTBOOK'),qr/NEXT PAGE/,'PET pagination';
like read_page('LIST_2'),qr/PET VISITOR/,'PET greeting on older page';
like read_page('LIST_2'),qr/PREVIOUS PAGE/,'previous page navigation';
my $bad=$app->call($b->normalize(query=>{file=>'../../GUESTBOOK.PRG'}));
is $bad->status,404,'selector traversal rejected';
done_testing;
