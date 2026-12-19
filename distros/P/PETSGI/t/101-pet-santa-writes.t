use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
BEGIN {
    eval {
        require DBI;
        require DBD::SQLite;
        require DBD::SQLite::Constants;
        DBD::SQLite::Constants::SQLITE_OPEN_READONLY();
        1;
    } or plan skip_all => 'PET Santa needs SQLite with read-only support';
    plan skip_all => 'Santa forms need /dev/urandom' unless -r '/dev/urandom';
}
use PETSGI::App::PETSanta;
use PETSGI::App::Santa;
use PETSGI::Binding::PETdiskMax;
use PETSGI::Target::PET40;
use MIME::Base64 qw(encode_base64);
my $db=tempdir(CLEANUP=>1).'/test.sqlite';
my $seed=PETSGI::App::Santa->new(db=>$db); $seed->initialize; $seed->seed;
my $bind=PETSGI::Binding::PETdiskMax->new;
my $app=PETSGI::App::PETSanta->new(db=>$db,writable=>1,target=>PETSGI::Target::PET40->new(default_device=>9));
my $ro=PETSGI::App::PETSanta->new(db=>$db);
sub read_page {
 my ($name)=@_;
 my $res=$app->call($bind->normalize(query=>{file=>"$name.PRG"}));
 is $res->status,200,"$name readable";
 return $res->body;
}
sub write_form {
 my ($body,$q,$method,$instance)=@_;
 return ($instance||$app)->call($bind->normalize(method=>$method||'PUT',query=>$q||{f=>'PETFORM.SEQ',n=>1,b64=>1}, body=>encode_base64($body,'')));
}
my $ledger=read_page('SANTA');
like $ledger,qr/ADD A CHILD/,'add control';
like read_page('LIST_2'),qr/ADD A CHILD/,'full middle page';
my $add=read_page('ADD_1');
like $add,qr/PETFORM,S,W/,'native sequential write';
my ($nonce)=$add =~ /SAVE,0,0,1,([A-F0-9]{24}),/;
ok $nonce,'form nonce';
my $body="SAVE,0,0,1,$nonce,AGENT TEST,TRAIN,BOOK\r";
is write_form($body)->status,200,'create';
is $seed->totals->{total},31,'added one shared record';
is write_form($body)->status,200,'duplicate receipt accepted';
is $seed->totals->{total},31,'no duplicate';
my $id=$seed->receipt_child(lc substr($nonce,0,12));
ok $id,'receipt identifies record';
like read_page('R_'.substr($nonce,0,12)),qr/CHANGE SAVED/,'receipt confirmed';
is $seed->child($id)->{toy1},'TRAIN','shared database';
for my $check (1,2) {
 my $prg=read_page("CHECK_${id}_1");
 my ($rev,$n)=$prg =~ /CHECK,$id,(\d+),1,([A-F0-9]{24})/;
 ok $n,'check nonce';
 is write_form("CHECK,$id,$rev,1,$n\r")->status,200,"check $check";
 is $seed->child($id)->{checks},$check,'persisted check';
}
my $edit=read_page("EDIT_${id}_1");
my ($rev,$n)=$edit =~ /SAVE,$id,(\d+),1,([A-F0-9]{24}),/;
ok $n,'edit nonce';
is write_form("SAVE,$id,$rev,1,$n,AGENT TEST,DRUM,\r")->status,200,'edit';
is $seed->child($id)->{checks},0,'edit resets check count';
is $seed->child($id)->{toy1},'DRUM','edited shared record';
is write_form($body, {op=>'create',f=>'PETFORM.SEQ',b64=>1},'GET')->status,405,'no mutation by GET';
is write_form($body,{f=>'PETFORM.SEQ',b64=>1})->status,405,'no append';
is write_form($body,undef,undef,$ro)->status,404,'read-only fallback';
is write_form('bad')->status,400,'invalid input rejected';
is $seed->totals->{total},31,'no unexpected records';
done_testing;

