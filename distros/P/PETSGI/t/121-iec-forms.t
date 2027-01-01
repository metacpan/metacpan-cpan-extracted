use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
BEGIN {
    eval { require DBI; require DBD::SQLite; 1 } or plan skip_all=>'SQLite optional';
}
use PETSGI::App::IECForms;
use PETSGI::App::Guestbook;
use PETSGI::App::Santa;
use PETSGI::Target::IECForms;
my $dir=tempdir(CLEANUP=>1);
my $g="$dir/guest.sqlite";
my $db=DBI->connect("dbi:SQLite:dbname=$g",'','',{RaiseError=>1});
$db->do('CREATE TABLE entry (id INTEGER PRIMARY KEY, alias TEXT, message1 TEXT, message2 TEXT, nonce TEXT UNIQUE, digest TEXT, created TEXT DEFAULT CURRENT_TIMESTAMP)');
$db->do('INSERT INTO entry(alias,message1,message2,nonce,digest) VALUES (?,?,?,?,?)',undef,'OLD','HI','','legacy','legacy');
$db->disconnect;
my $guest=PETSGI::App::Guestbook->new(db=>$g,platform=>'c64',interface=>'meatloaf');
$guest->initialize;$guest->initialize;
is PETSGI::App::Guestbook::origin_label($guest->entry(1)),'Unknown','legacy row remains unknown';
my $santa=PETSGI::App::Santa->new(db=>"$dir/santa.sqlite");
$santa->initialize;$santa->seed;
sub write_payload {
    my ($model,$kind,$desc,@v)=@_;
    my $form=$desc->{form};my $a=$form->{submit}{action};my $h=$form->{submit}{hidden};
    my @k=$a eq 'sign'?qw(p nonce):qw(id rev p nonce);
    my $raw=join(',',uc($a),@$h{@k},@v)."\r";
    return ($raw,PETSGI::App::IECForms->write_form($model,$kind,$raw));
}
my ($payload,$rc)=write_payload($guest,'guestbook',$guest->sign(1),'TEST','HELLO','WORLD');
is $rc,200,'C64 signs';is $guest->entry(2)->{platform},'c64','platform stored';
is $guest->entry(2)->{interface},'meatloaf','interface stored';
my $other=PETSGI::App::Guestbook->new(db=>$g,platform=>'c128',interface=>'meatloaf');
is(PETSGI::App::IECForms->write_form($other,'guestbook',$payload),200,'retry accepted');
is $guest->listing(1)->{total},2,'retry creates no duplicate';
is $guest->entry(2)->{platform},'c64','retry cannot change origin';
($payload,$rc)=write_payload($other,'guestbook',$other->sign(1),'TEST128','HELLO','');
is $rc,200,'C128 signs';is $guest->entry(3)->{platform},'c128','native C128 attribution';
is(PETSGI::App::IECForms->write_form($guest,'guestbook',"SIGN,1,bad,NOT,VALID,\r"),409,'invalid nonce rejected');
my $add=$santa->edit(0,1);
($payload,$rc)=write_payload($santa,'santa',$add,'TEST','TOY','');
is $rc,200,'add child';
my $child=$santa->receipt_child(substr($add->{form}{submit}{hidden}{nonce},0,12));
ok $child,'receipt resolves';
is(PETSGI::App::IECForms->write_form($santa,'santa',$payload),200,'same submission idempotent');
is $santa->totals->{total},31,'only one new child';
my $check=$santa->check_page($child,1);
($payload,$rc)=write_payload($santa,'santa',$check);is $rc,200,'first check';
is(PETSGI::App::IECForms->write_form($santa,'santa',$payload),200,'retry check idempotent');
is $santa->child($child)->{checks},1,'one check';
($payload,$rc)=write_payload($santa,'santa',$santa->check_page($child,1));is $rc,200,'second check';
is $santa->child($child)->{checks},2,'checked twice';
($payload,$rc)=write_payload($santa,'santa',$santa->edit($child,1),'TEST','BOOK','');is $rc,200,'edit';
is $santa->child($child)->{checks},0,'edit resets checks';
for my $target (qw(c64 c128)) {
    for my $pair ([$santa,'santa',qw(menu list_2 child_1_1 edit_1_1 add_1 check_2_1 workshop nonsense)],[$guest,'guestbook',qw(menu entry_2_1 sign_1 nonsense)]) {
        my ($model,$kind,@pages)=@$pair;
        for my $page (@pages) {
            my $prg=PETSGI::Target::IECForms->render($model->get($page),target=>$target,
                url=>"http://example.test/cgi-bin/$target/meatloaf/$kind.cgi",tag=>'abcdef123456');
            is unpack('v',$prg),$target eq 'c64'?0x0801:0x1c01,"$target $page address";
            ok length($prg)<8192,'bounded PRG';
            my $base=unpack('v',$prg);my $off=2;my $valid=1;
            while (my $next=unpack('v',substr($prg,$off,2))) {
                my $n=$next-$base+2;
                if ($n<$off+6||$n+2>length($prg)||substr($prg,$n-1,1) ne "\0") {$valid=0;last}
                $off=$n;
            }
            ok $valid && $off+2==length($prg),'valid links';
        }
    }
}
# Native C128 Santa decorations, without touching other target renderers.
my %opts=(url=>'http://example.test/ml/c128/santa',tag=>'abcdef123456');
my $native=PETSGI::Target::IECForms->render(
    PETSGI::App::IECForms->snapshot($santa,'menu'),target=>'c128',%opts);
like $native,qr/NORTH POLE TOY DEPARTMENT/,'80-column decorative summary';
like $native,qr/MERRY CHRISTMAS!/,'native Santa preview';
my $letter=PETSGI::Target::IECForms->render($santa->detail(1,1),target=>'c128',%opts);
like $letter,qr/SPECIAL DELIVERY/,'letter layout';
like $letter,qr/CHECK 1 \[X\]   CHECK 2 \[X\]/,'two checks visibly marked';
my $workshop=PETSGI::Target::IECForms->render($santa->workshop,target=>'c128',%opts);
like $workshop,qr/CHRISTMAS READINESS:/,'readiness progress';
like(PETSGI::Target::IECForms->render($santa->detail(1,1),target=>'c64',%opts),qr/DEAR SANTA/,'C64 festive letter');
unlike(PETSGI::Target::IECForms->render($guest->listing(1),target=>'c128',%opts),qr/NORTH POLE TOY DEPARTMENT/,'Guestbook renderer remains unchanged');
done_testing;
