use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
BEGIN {
    eval { require DBI; require DBD::SQLite; 1 } or plan skip_all => 'SQLite optional';
    plan skip_all => 'Guestbook forms need /dev/urandom' unless -r '/dev/urandom';
}
use PETSGI::App::Guestbook;
use PETSGI::Target::X16::Guestbook;
my $dir=tempdir(CLEANUP=>1);
my $app=PETSGI::App::Guestbook->new(db=>"$dir/book.sqlite");$app->initialize;
sub check_page {
    my ($p,$kind)=@_;
    is $p->{kind},$kind,"$kind screen";
    my $prg=PETSGI::Target::X16::Guestbook::render($p);
    is unpack('v',substr($prg,0,2)),0x0801,'BASIC load address';
    ok length($prg)<=4096,'resident PRG budget';
}
check_page($app->get('menu'),'list');
is scalar(@{$app->get('menu')->{rows}}),0,'empty book';
my $sign=$app->get('sign_1');check_page($sign,'form');
my %f=(%{$sign->{form}{submit}{hidden}},alias=>'VISITOR',message1=>'MERRY CHRISTMAS',message2=>'HELLO PERL');
my $r=$app->mutate('sign',{%f});check_page($r,'detail');
is $r->{record}{message2},'HELLO PERL','second line saved';
my $dup=$app->mutate('sign',{%f});like $dup->{message},qr/ALREADY SIGNED/,'idempotent retry';
is scalar(@{$app->get('menu')->{rows}}),1,'no duplicate';
check_page($app->mutate('sign',{%f,message1=>'DIFFERENT'}),'error');
check_page($app->mutate('sign',{%f,nonce=>('a'x24),message1=>'"SYS 8192"'}),'error');
check_page($app->mutate('sign',{%f,nonce=>('b'x24),alias=>''}),'form');
check_page($app->mutate('sign',{%f,nonce=>('c'x24),message1=>'A'x25}),'error');
check_page($app->mutate('sign',{%f,extra=>1}),'error');
check_page($app->get('entry_999_1'),'error');
for (1..8) {
    my $s=$app->get('sign_1');
    my $r=$app->mutate('sign',{%{$s->{form}{submit}{hidden}},alias=>'A'x24,message1=>'Z'x24,message2=>'Y'x24});
    is $r->{kind},'detail','bounded max length entry';
}
my $p=$app->get('menu');check_page($p,'list');is scalar(@{$p->{rows}}),8,'first page eight';is $p->{actions}{N},'list_2','next';
$p=$app->get('list_2');check_page($p,'list');is scalar(@{$p->{rows}}),1,'second page';is $p->{actions}{P},'list_1','previous';
my $db=$app->{db};for (10..250) {$db->do('INSERT INTO entry(alias,message1,nonce,digest) VALUES(?,?,?,?)',undef,'TEST','TEST',sprintf('%024x',$_),'test')}
my $s=$app->get('sign_1');$r=$app->mutate('sign',{%{$s->{form}{submit}{hidden}},alias=>'CAP',message1=>'CAP',message2=>''});
like $r->{message},qr/FULL/,'entry cap';
is $db->selectrow_array('SELECT COUNT(*) FROM entry'),250,'no overflow';
done_testing;
