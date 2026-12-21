use strict;
use warnings;
use Test::More;
use Digest::SHA qw(sha256_hex);
use PETSGI::BASIC::Program;
use PETSGI::App::Demo;
use PETSGI::App::IECLab;
use PETSGI::App::PETPilot;
use PETSGI::App::PETSanta;
use PETSGI::App::PETGuestbook;
use PETSGI::Context;
use PETSGI::Request;
use PETSGI::Target::PET40;
use PETSGI::Target::IEC;
use PETSGI::Target::X16::Form;
use PETSGI::Target::X16::MeatloafForm;
use PETSGI::Target::X16::Santa;
use PETSGI::Target::X16::Guestbook;

sub snapshots {
    my $pet=PETSGI::Target::PET40->new(default_device=>9);
    my %snap;
    my $pilot=PETSGI::App::PETPilot->new(target=>$pet);
    for my $name (qw(START HELLO INPUT JINGLE E_BRETT)) {
        my $r=$pilot->call(PETSGI::Request->new(operation=>'READ',resource=>"$name.PRG"));
        die "$name failed" unless $r->status==200;
        $snap{"pet-$name"}=$r->body;
    }
    {
        no warnings 'redefine';
        local *PETSGI::App::Demo::_timestamp=sub { '2026-12-20 12:34:56' };
        my $ctx=PETSGI::Context->new(target=>$pet,request=>PETSGI::Request->new(binding=>'petdisk-max',operation=>'READ'));
        $snap{demo}=PETSGI::App::Demo::_demo_program($ctx)->prg;
    }
    for my $id (qw(x16 vic20 c64 c64u c128)) {
        my $ctx=PETSGI::Context->new(target=>PETSGI::Target::IEC->new(id=>$id));
        $snap{"conference-$id"}=PETSGI::App::IECLab::_program($ctx,'conference')->prg;
    }
    my @fields=({name=>'name',label=>'NAME',value=>'ALICE',maxlength=>22,required=>1},
        {name=>'toy1',label=>'TOY ONE',value=>'TRAIN',maxlength=>22},
        {name=>'toy2',label=>'TOY TWO',value=>'BOOK',maxlength=>22});
    my $hidden={id=>1,rev=>2,p=>1,nonce=>'abcdef0123456789abcdef01'};
    my $save={fields=>\@fields,submit=>{action=>'save',hidden=>$hidden,label=>'SAVE'},
        cancel=>{page=>'list_1'}};
    my $check={fields=>[],submit=>{action=>'check',hidden=>$hidden,label=>'CHECK'},
        cancel=>{page=>'list_1'}};
    my $record={name=>'ALICE',toy1=>'TRAIN',toy2=>'BOOK',checks=>1};
    my $base={title=>'SANTA',subtitle=>'TEST',controls=>'CONTROL',message=>'MESSAGE'};
    my $petctx=bless {target=>$pet},'Local::HEREDOC::Target';
    $snap{'pet-santa-save'}=PETSGI::App::PETSanta::_form_program($petctx,{%$base,form=>$save,record=>$record})->prg;
    $snap{'pet-santa-check'}=PETSGI::App::PETSanta::_form_program($petctx,{%$base,form=>$check,record=>$record})->prg;
    my $sign={fields=>\@fields,submit=>{action=>'sign',hidden=>{p=>1,nonce=>$hidden->{nonce}},label=>'SIGN'},
        cancel=>{page=>'list_1'}};
    $snap{'pet-guestbook-sign'}=PETSGI::App::PETGuestbook::_form_program($petctx,{%$base,form=>$sign})->prg;
    my $rows=[{label=>'ALICE TRAIN BOOK',to=>'child_1_1'}];
    my $actions={A=>'add_1',R=>'list_1'};
    my @santa=(
        {kind=>'ledger',rows=>$rows,actions=>$actions},
        {kind=>'ledger',rows=>[],actions=>$actions},
        {kind=>'letter',record=>$record,choices=>[['B','BACK','list_1'],['C','CHECK','check_1_1']]},
        {kind=>'form',form=>$save},
        {kind=>'check',record=>$record,form=>$check},
        {kind=>'workshop',stats=>{total=>3,toys=>4,once_count=>1,ready=>1},progress=>{percent=>33}},
    );
    my @guest=(
        {kind=>'list',rows=>$rows,actions=>$actions},
        {kind=>'form',form=>$sign},
        {kind=>'detail',record=>{alias=>'ALICE',created=>'2026-12-20 12:34:56',message1=>'HELLO',message2=>'PERL'},back=>'list_1'},
    );
    for my $transport (qw(serial meatloaf)) {
        my %o=$transport eq 'serial'?(): (meatloaf=>1,url=>'http://example.test/cgi-bin/santa.cgi',unit=>8);
        for my $i (0..$#santa) {
            $snap{"santa-$transport-$i"}=PETSGI::Target::X16::Santa::render({%$base,%{$santa[$i]}},%o);
        }
        for my $i (0..$#guest) {
            $snap{"guest-$transport-$i"}=PETSGI::Target::X16::Guestbook::render({%$base,%{$guest[$i]}},%o);
        }
    }
    return \%snap;
}
sub Local::HEREDOC::Target::target { $_[0]{target} }

# Fingerprints generated before the heredoc-only refactor (dca4440).
# Intentional future BASIC behavior changes may update the affected fixture.
my %expected=(
    'conference-c128'         => '239f70bcdf1329fd04f74ac7bc06517933214e207217d2cb34fb07a8fc94c4d3',
    'conference-c64'          => 'a0c85c0d8c17325abad5a4f6a6871563b84465328f7e660d021826dbf3ff3fc9',
    'conference-c64u'         => '6387740a3b0e86f8338e75bb2ab959b3c578196188d4f2d3991f4a20c432e359',
    'conference-vic20'        => 'ae2476eb8552d4ed2d23a0f13fd0035dd186ad4dcfc92771707098efd7af7d54',
    'conference-x16'          => '37c1b43fc196b1574d0b1373f7136e9277dfedfb3d22ef6895a8992508b616a6',
    'demo'                    => '5cb83e92c36e1dcf092a01a11f80910301df16779c1ec7572b616ccb6cbbaef6',
    'guest-meatloaf-0'        => '5a6650c629156f3286665b30181970f503e783390dbd935c45a6174711089d3d',
    'guest-meatloaf-1'        => '7cf6363fd58b39a68c112f8536a1884f5126892a308a380eeb76933592f8167d',
    'guest-meatloaf-2'        => 'e4d3963b71090432ed2b809d208d3fdc45f78ebd7a1e98dd05a9e5e5fb7abe05',
    'guest-serial-0'          => 'dbec0b5b7e9380babd82e3279cf52f71c762bca4c64061a7d2818f9ecb1e6bc8',
    'guest-serial-1'          => 'd14ed93c483bc553dabe7435e704bd11161796529eb3275d91e468b2736fc84c',
    'guest-serial-2'          => '0ce2744ef380b5fc164fc78fc493179506e84eddcafc97bbfb4b25158df2f062',
    'pet-E_BRETT'             => '4c100b4559d653b756974fad598861665faac67645142bc999544c994b2eceb2',
    'pet-HELLO'               => 'd50ac0d4f2b6b433120babba66f167de542a2320263bab82f30e63db75fbcdf6',
    'pet-INPUT'               => 'a426e3f7188a2b4db1cdccf9cac19b03bf9daeea14d3a07feb5fcee3c4f4bc9b',
    'pet-JINGLE'              => '9a672932ac372eba6e9ce35526802d9859f3c7ad824a04e3773d02c44ba0ffec',
    'pet-START'               => '3ce80ad5c255ffc0e449e27fd22a2f20a1fb9c93384648e126ebde2765f12d14',
    'pet-guestbook-sign'      => 'd14f8a71683f7e1de099ec280500f4f8c54d19d3155c3ab82c5ae915f9cf2c6a',
    'pet-santa-check'         => '61c79b23fc7b99a07d5c49975f3c1acec487af9ce8e387bf428f1eb3e6fec9ef',
    'pet-santa-save'          => '1d77f55c74b0dd9a1665ff7df6fd760b73402045bc0a1d0f1ba67cb8ab693bb7',
    'santa-meatloaf-0'        => 'c7677bc8f42ea71287edac2ffc928b44158c4fb758f90c2fdd0444c2d450ad0a',
    'santa-meatloaf-1'        => 'a30ad8b4cc5d0f2443f153be6514bf4a74d5b6fcf3792c6d2b7f52ecc0405079',
    'santa-meatloaf-2'        => '3f697352fa0b7a7d9785b0af2b6745fb96779c0cfe2deec929a5de1f39695074',
    'santa-meatloaf-3'        => 'eb7df9f5baa749c13aaa556f87bacc8a90d994a2fb220b96328f52f3d8741af6',
    'santa-meatloaf-4'        => 'f7e08094c119d66c70a8ffc24fee4b6dbd955a66e4652932dbc7928df24aa8cf',
    'santa-meatloaf-5'        => '729f78941c6989682e7c4cc15f263524dcd4a9fb6ffad56ae5fe5a01eadddd14',
    'santa-serial-0'          => '310b3b216b758b8a1346054fd2ea2f1bf38190321b224efaf0ffc1c4b0a49f73',
    'santa-serial-1'          => 'a26d9a1243c0ae90c8f469c88b127aca28a91adc4cf7d5e2ce227fbf6ba382bf',
    'santa-serial-2'          => '43b4fec722cb62eecb9cf790d8c9085504d17c923f6aff7a23afdc436f230ebc',
    'santa-serial-3'          => 'faa156272bf36208e66e8602cf1c63d04a1ae4688f39cb5069ffd9c52550edd8',
    'santa-serial-4'          => '0bba0e49d60d12be370315ba81780b09bf16f3b89b4df0f05dc79b7261ea079a',
    'santa-serial-5'          => 'eaf06b5794ed18435087cac0f7d4ee69d393ec7dde8e15562b05d557d5ecc619',
);
my $snap=snapshots();
is_deeply [sort keys %$snap],[sort keys %expected],'all expected fixtures rendered';
for my $key (sort keys %expected) {
    is sha256_hex($snap->{$key}),$expected{$key},"$key PRG matches pre-heredoc bytes";
}
open my $fh,'-|',$^X,'server/x16/apps/catalog/build-catalog-countdown.pl' or die $!;
binmode $fh;
my $countdown=do {local $/; <$fh>};
ok close($fh),'catalog countdown generator completed';
is sha256_hex($countdown),'a9b94d5d131887a7de014b2356015e8a9d193b5453a4b226ca02254e52329664','countdown PRG matches pre-heredoc bytes';
done_testing;
