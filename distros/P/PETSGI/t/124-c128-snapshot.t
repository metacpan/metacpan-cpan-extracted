use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use PETSGI::App::IECLab;
use PETSGI::Request;
use PETSGI::Target::IEC;
for my $target (qw(c128 c64 c64u vic20 x16)) {
    my $app=PETSGI::App::IECLab->new(target=>PETSGI::Target::IEC->new(id=>$target),kind=>'diagnostics');
    my $private=$app->call(PETSGI::Request->new(operation=>"READ",resource=>"REUWRITE.PRG"));
    is $private->status,404,"private disposable write fixture is not public ($target)";
    for my $name (qw(BENCH.PRG REU.PRG REUCACHE.PRG)) {
        my $r=$app->call(PETSGI::Request->new(operation=>'READ',resource=>$name));
        is $r->status,$target eq 'c128'?200:404,"$name only exists on native C128 ($target)";
        is unpack('v',$r->body),0x1c01,'native address' if $target eq 'c128';
    }
}
SKIP: {
    eval {require DBI;require DBD::SQLite;1} or skip 'SQLite optional', 1;
    require PETSGI::App::IECForms;
    my $dir=tempdir(CLEANUP=>1);
    my $s=PETSGI::App::Santa->new(db=>"$dir/s.sqlite");
    $s->initialize;$s->seed;
    my $g=PETSGI::App::Guestbook->new(db=>"$dir/g.sqlite",platform=>'c128',interface=>'meatloaf');$g->initialize;
    for my $i (1..20) {
        my $f=$g->sign(1)->{form};
        my $r=PETSGI::App::IECForms->write_form($g,'guestbook',join(',', 'SIGN',1,
            $f->{submit}{hidden}{nonce},sprintf('NICKNAME %02d',$i),'X'x24,'Y'x24)."\r");
        is $r,200,"seed $i";
    }
    for my $pair ([$s,12,30],[$g,8,20]) {
        my ($app,$per,$total)=@$pair;
        my $d=PETSGI::App::IECForms->snapshot($app,'menu');
        is scalar(@{$d->{records}}),2*$per,'bounded two-page snapshot';
        is $d->{page},1,'first page stable';
        is_deeply [map {$_->{id}} @{$d->{records}}],[map {$_->{id}}
            (@{$app->listing(1)->{records}},@{$app->listing(2)->{records}})],'same model order';
        my $last=PETSGI::App::IECForms->snapshot($app,'list_3');
        is scalar(@{$last->{records}}),$total-2*$per,'last partial page';
        for my $desc ($d,$last) {
            my $prg=PETSGI::Target::IECForms->render($desc,target=>'c128',url=>'http://example.test/form.cgi',tag=>'abcdef123456');
            is unpack('v',$prg),0x1c01,'C128 address';
            ok length($prg)<8192,'bounded native snapshot';
            like $prg,qr/\xfe\x1a/,'native WINDOW token';
            like $prg,qr/\xd4/,'native INSTR token';
        }
        is scalar(@{$app->listing(1)->{records}}),$per,'ordinary model pagination unchanged';
        ok $app->{db}->{AutoCommit},'read snapshot transaction closed';
    }
    require PETSGI::Target::C128Cache;
    for my $pair ([$s,'santa'],[$g,'guestbook']) {
        my ($app,$kind)=@$pair;
        my $a=PETSGI::App::IECForms->snapshot($app,'menu',1,$kind);
        my $b=PETSGI::App::IECForms->snapshot($app,'list_3',1,$kind);
        like $a->{generation},qr/^[a-f0-9]{16}$/,'fixed generation';
        is $a->{generation},$b->{generation},'same generation across selectors';
        my $prg=PETSGI::Target::C128Cache->render($a,target=>'c128',app=>$kind,
            generation=>$a->{generation},selector=>'menu',url=>'http://example.test/form.cgi',tag=>'abcdef123456');
        ok length($prg)<16384,'bounded optional program';
        my %sym=%PETSGI::Target::C128Engine::addr;
        my $base=unpack('v',$prg);
        is substr($prg,2+$sym{unpack}-$base,16),
           substr(PETSGI::Target::C128Engine::bytes(),$sym{unpack}-$sym{start},16),
           'native unpack entry loaded at its linked address';
        if ($kind eq 'santa') {$app->{db}->do("UPDATE child SET checks=0,rev=rev+1")}
        else {$app->{db}->do("UPDATE entry SET message1='CHANGED'")}
        my $c=PETSGI::App::IECForms->snapshot($app,'menu',1,$kind);
        isnt $c->{generation},$a->{generation},'server data change invalidates generation';
    }
    my $guest_prg = sub {
        PETSGI::Target::IECForms->render($_[0],target=>'c128',url=>'http://example.test/'.('a'x79),tag=>'abcdef123456');
    };
    my $mail=$guest_prg->(PETSGI::App::IECForms->snapshot($g,'menu'));
    like $mail,qr/NORTH POLE POST OFFICE/,'native VDC mailbox';
    like $mail,qr/SELECTED GREETING/,'native postcard preview';
    like $mail,qr/RETURN READ/,'mailbox read control';
    my $sign=$guest_prg->($g->sign(1));
    like $sign,qr/SIGN OUR GUESTBOOK/,'festive signing form';
    like $sign,qr/OPTIONAL/,'second line remains optional';
    my $card=$guest_prg->($g->detail(1,1,'SAVED SUCCESSFULLY.'));
    like $card,qr/SPECIAL DELIVERY/,'native postcard';
    like $card,qr/VIA: C128 .* MEATLOAF/,'origin survives rendering';
    like $card,qr/SAVED SUCCESSFULLY/,'save receipt on the postcard';
    $g->{db}->do("UPDATE entry SET alias=?,message1=?,message2=?",undef,'Z'x24,'M'x24,'N'x24);
    ok length($guest_prg->(PETSGI::App::IECForms->snapshot($g,'menu')))<8192,
        'two full pages of maximum-width greetings fit the native form bound';
    $g->{db}->do('DELETE FROM entry');
    like $guest_prg->(PETSGI::App::IECForms->snapshot($g,'menu')),
        qr/NO GREETINGS YET. PRESS A TO SIGN/,'empty mailbox invites first greeting';
    # Add maximum-width model values; a complete two-page cache remains
    # within the old native form delivery bound.
    my $db=$s->{db};
    $db->do("UPDATE child SET name=?,toy1=?,toy2=?",undef,'A'x22,'B'x22,'C'x22);
    my $d=PETSGI::App::IECForms->snapshot($s,'menu');
    my $prg=PETSGI::Target::IECForms->render($d,target=>'c128',url=>'http://example.test/form.cgi',tag=>'abcdef123456');
    ok length($prg)<8192,'maximum-width Santa snapshot bounded';
}
done_testing;
