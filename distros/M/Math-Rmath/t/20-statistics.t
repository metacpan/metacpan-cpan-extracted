use v5.36;
use Test::More;
use Math::Rmath;
my $x = mv(1,2,3,4);
is($x->length,4,'metadata length');
is($x->sum->to_scalar,10,'sum');
is($x->mean->to_scalar,2.5,'mean');
is($x->median->to_scalar,2.5,'even median');
is(mv(9,1,5)->median->to_scalar,5,'odd median');
cmp_ok(abs($x->var->to_scalar-5/3),'<',1e-14,'sample variance');
cmp_ok(abs(mv(2,2,3,NaN,NA)->sd(na_rm=>true)->to_scalar-sqrt(1/3)),'<',1e-14,'sd removes NA and NaN');
ok(!defined(mv(1,NA,NaN)->sum->to_scalar),'NA dominates NaN in summary');
ok(mv(1,NaN)->sum->is_nan->to_scalar,'NaN remains distinct');
ok(mv(1,NA)->max->is_na->to_scalar,'NA max');
ok(mv(NaN,1)->min->is_nan->to_scalar,'NaN min');
is_deeply($x->quantile->to_arrayref,[1,1.75,2.5,3.25,4],'type 7 quantiles');
is($x->IQR->to_scalar,1.5,'IQR');
is($x->quantiles(probs=>.5)->to_scalar,2.5,'quantiles alias');
is(mv()->sum->to_scalar,0,'empty sum');
ok(mv()->mean->is_nan->to_scalar,'empty mean');
ok(mv(1)->sd->is_na->to_scalar,'insufficient sample sd');
is(mv()->min->to_scalar,Inf,'empty min');
is(mv()->max->to_scalar,-Inf,'empty max');
cmp_ok(abs(mv(1000,1000)->logspace_sum->to_scalar-(1000+log(2))),'<',1e-12,'stable logspace sum');
is(mv()->logspace_sum->to_scalar,-Inf,'empty logspace sum');
is(mv(Inf,2)->logspace_sum->to_scalar,Inf,'infinite logspace sum');
is_deeply(mv(89,1,2,NA,NaN)->sort->to_arrayref,[1,2,89],'default sort drops missing');
is_deeply(Math::Rmath::sort(mv(89,1,2,NA,NaN))->to_arrayref,[1,2,89],'qualified sort avoids Perl CORE sort');
ok(!__PACKAGE__->can('sort'),'sort is not exported into the caller');
my $ordered = mv(3,NA,6,NaN,2,1);
is_deeply($ordered->order(na_last=>true)->to_arrayref,[5,4,0,2,1,3],'Perl zero-based order example');
subtest 'order and argsort consistently use zero-based indices' => sub {
    for my $options ([],[na_last=>true],[na_last=>false],
            [decreasing=>true],[na_last=>true,decreasing=>true],
            [na_last=>true,na_rm=>true]) {
        my $v = mv(3,NA,3,NaN,1,2);
        my $expected = $v->argsort(@$options)->to_arrayref;
        is_deeply($v->order(@$options)->to_arrayref,$expected,'method order matches argsort');
        is_deeply(order($v,@$options)->to_arrayref,$expected,'free order matches argsort');
        is_deeply(argsort($v,@$options)->to_arrayref,$expected,'free argsort matches method');
    }
    is_deeply(mv()->order->to_arrayref,[],'empty permutation');
    is_deeply(mv(42)->order->to_arrayref,[0],'single element has index zero');
    my $v = mv(30,10,20);
    is_deeply($v->slice($v->order)->to_arrayref,[10,20,30],
        'order result can directly index the original vector');
};
is_deeply($ordered->argsort(na_last=>true)->to_arrayref,[5,4,0,2,1,3],'zero-based argsort');
is_deeply($ordered->sort(na_last=>true)->is_na->to_arrayref,[0,0,0,0,1,1],'retained NA and NaN at end');
is_deeply($ordered->sort(na_last=>true)->is_nan->to_arrayref,[0,0,0,0,0,1],'NA ordered before NaN');
is_deeply(mv(2,1,2,1)->argsort(decreasing=>true)->to_arrayref,[0,2,1,3],'stable descending ties');
ok((mv(Inf)+mv(-Inf))->is_nan->to_scalar,'Inf plus negative Inf');
ok((mv(Inf)-mv(Inf))->is_nan->to_scalar,'Inf minus Inf');
ok((mv(Inf)*0)->is_nan->to_scalar,'Inf times zero');
for my $n (1..60) {
    my @a = map { ($_*19)%17-9 } 1..$n;
    # Independent counting oracle for these bounded integer fixtures; no Perl sort.
    my @sorted = map { my $value = $_; grep { $_ == $value } @a } -9..7;
    my $expected = $n%2 ? $sorted[int($n/2)] : ($sorted[$n/2-1]+$sorted[$n/2])/2;
    is(mv(@a)->median->to_scalar,$expected,"quickselect median length $n");
}
done_testing;
