use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
BEGIN {
    eval { require DBI; require DBD::SQLite; 1 } or plan skip_all => 'SQLite optional';
    plan skip_all => 'Santa forms need /dev/urandom' unless -r '/dev/urandom';
}
use lib 'lib';
use PETSGI::App::Santa;
use PETSGI::Target::X16::Santa;
use PETSGI::Form qw(form field submit cancel);
use PETSGI::Widget qw(progress);
my $dir=tempdir(CLEANUP=>1);
my $db="$dir/good.sqlite";
my $s=PETSGI::App::Santa->new(db=>$db); $s->initialize; $s->seed; $s->seed;
is $s->totals->{total},30,'seed is idempotent';
is $s->child(21)->{name},'WILL','Will is seeded';
for my $p (qw(menu list_2 list_3 add_1 edit_7_1 child_7_1 check_7_1 workshop)) {
    my $b=PETSGI::Target::X16::Santa::render($s->get($p));
    ok length($b)<=4096 && substr($b,0,2) eq "\1\10","valid linked page $p";
}
my $form=$s->get('add_1')->{form};
my %f=(%{$form->{submit}{hidden}},name=>'TINY TIM',toy1=>'TRAIN',toy2=>'');
my $r=$s->mutate('save',{%f}); my $id=$r->{record}{id};
is $r->{record}{name},'TINY TIM','create';
is $s->totals->{total},31,'one inserted';
is $s->mutate('save',{%f})->{record}{id},$id,'safe retry';
is $s->totals->{total},31,'no duplicate';
is $s->mutate('save',{%f,toy2=>'OTHER'})->{kind},'error','reused token with changed payload rejected';
for my $n(1..2) {
    my $p=$s->check_page($id,1); my %request=%{$p->{form}{submit}{hidden}};
    is $s->mutate('check',{%request})->{record}{checks},$n,"check $n";
    is $s->mutate('check',{%request})->{record}{checks},$n,"replayed check $n";
}
my %stale=%{$s->get("edit_".$id."_1")->{form}{submit}{hidden}};
my $edited=$s->mutate('save',{%stale,name=>'TINY TIM',toy1=>'TRAIN',toy2=>'BOOK'});
is $edited->{record}{checks},0,'editing resets both checks';
is $edited->{record}{toy2},'BOOK','update';
my $reopen=PETSGI::App::Santa->new(db=>$db);
is $reopen->child($id)->{toy2},'BOOK','persistent data';
is $s->mutate('save',{%stale,nonce=>PETSGI::App::Santa::nonce(),name=>'OTHER',toy1=>'',toy2=>''})->{kind},'error','stale revision rejected';
is $s->mutate('delete',{id=>$id})->{kind},'error','no delete';
my %bad=(%{$s->get('add_1')->{form}{submit}{hidden}},name=>'BAD',toy1=>'A',toy2=>'B',toy3=>'C');
is $s->mutate('save',\%bad)->{kind},'error','no third toy';
my $focus=$s->get("list_focus_$id");
like $focus->{rows}[$focus->{selected}-1]{label},qr/TINY TIM/,'return to correct row';
is progress('READINESS',2,3)->{percent},66,'progress descriptor';
is progress('READINESS',0,0)->{percent},0,'empty progress';
my $d=$s->{db}; $d->do('INSERT INTO child(name,toy1,toy2) VALUES(?,?,?)',undef,'Z'x22,'Z'x22,'Z'x22) for 32..250;
for my $p (1..21) {
    ok length(PETSGI::Target::X16::Santa::render($s->listing($p)))<=4096,"full-capacity list page $p";
}
done_testing;
