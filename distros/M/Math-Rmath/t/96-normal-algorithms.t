use v5.36;
use Test::More;
use Math::Rmath;

my @algorithms = ('Inversion','Box-Muller','Ahrens-Dieter',
    'Kinderman-Ramage','Buggy Kinderman-Ramage');
my %codes = ('Inversion'=>4,'Box-Muller'=>2,'Ahrens-Dieter'=>1,
    'Kinderman-Ramage'=>5,'Buggy Kinderman-Ramage'=>0);
for my $algorithm (@algorithms) {
    subtest $algorithm => sub {
        my $r = Math::Rmath::RNG->new(seed=>123,normal_kind=>$algorithm);
        is($r->normal_kind,$algorithm,'object reports algorithm');
        is($r->state->[0],10003+100*$codes{$algorithm},'R integer header');
        my $values = rnorm(9,rng=>$r)->to_arrayref;
        $r->set_seed(123);
        is_deeply(rnorm(9,rng=>$r)->to_arrayref,$values,'reseed replays odd-length draw');
        my $copy = $r->copy;
        my $checkpoint = $r->checkpoint;
        my $next = rnorm(7,rng=>$r)->to_arrayref;
        is_deeply(rnorm(7,rng=>$copy)->to_arrayref,$next,'copy retains cached state');
        is($r->checkpoint($checkpoint),$r,'checkpoint restore returns object');
        is_deeply(rnorm(7,rng=>$r)->to_arrayref,$next,'complete checkpoint resumes exactly');
        my $state = $r->state;
        my $restored = Math::Rmath::RNG->new(seed=>$state);
        is($restored->normal_kind,$algorithm,'state header selects normal kind');
        is_deeply($restored->state,$state,'integer state round trip');
        my $unrelated = Math::Rmath::RNG->new(seed=>999,normal_kind=>'Box-Muller');
        $r->set_seed(123);
        my @split;
        for (1..9) {
            push @split,rnorm(1,rng=>$r)->to_scalar;
            rnorm(3,rng=>$unrelated);
        }
        is_deeply(\@split,$values,'interleaved generators have isolated caches');
        $r->set_seed(123);
        my $before = $r->checkpoint;
        is(rnorm(0,rng=>$r)->length,0,'zero count');
        is_deeply($r->checkpoint,$before,'zero count preserves cache and state');
        eval { $r->normal_kind('not-an-algorithm') };
        isa_ok($@,'X::Rmath::InvalidArgument');
        is_deeply($r->checkpoint,$before,'invalid switch does not mutate');
        my $invalid = { %$before, box_muller=>NaN };
        eval { $r->checkpoint($invalid) };
        isa_ok($@,'X::Rmath::InvalidArgument');
        is_deeply($r->checkpoint,$before,'invalid checkpoint is atomic');
    };
}

my $box = Math::Rmath::RNG->new(seed=>123,normal_kind=>'Box-Muller');
rnorm(1,rng=>$box);
cmp_ok(abs($box->checkpoint->{box_muller}),'>',0,'odd Box-Muller draw caches a normal');
my $integer_state = $box->state;
$box->state($integer_state);
is($box->checkpoint->{box_muller},0,'integer-only restoration explicitly clears cache');
$box->normal_kind('Inversion');
is($box->normal_kind,'Inversion','normal algorithm can change without replacing object');

{
    local $Math::Rmath::RNG = Math::Rmath::RNG->new(seed=>123);
    is(RNGkind(undef,'Box-Muller'),'Mersenne-Twister','normal-only global switch');
    is($Math::Rmath::RNG->normal_kind,'Box-Muller','scoped selection updated');
    set_seed(123);
    my $actual = rnorm(5)->to_arrayref;
    my $reference = Math::Rmath::RNG->new(seed=>123,normal_kind=>'Box-Muller');
    is_deeply($actual,rnorm(5,rng=>$reference)->to_arrayref,'global selection reaches rnorm');
    RNGkind("L'Ecuyer-CMRG");
    is($Math::Rmath::RNG->normal_kind,'Box-Muller','uniform switch preserves normal selection');
    my $state = Random_seed();
    is($state->[0],10207,'global serialization carries both kinds');
    Random_seed($state);
    is($Math::Rmath::RNG->normal_kind,'Box-Muller','global restore retains normal selection');
    my $jump = nextRNGStream($state);
    is($jump->[0],10207,'functional jump retains normal header');
}

my $calls = 0;
my $custom = Math::Rmath::RNG->new(seed=>123,normal_kind=>'user-supplied',
    normal=>sub { ++$calls; return .25 });
is_deeply(rnorm(3,mean=>2,sd=>4,rng=>$custom)->to_arrayref,[3,3,3],
    'normal callback returns standard normal value before location/scale');
is($calls,3,'normal callback invoked once per nondegenerate rnorm draw');
runif(2,rng=>$custom);
is($calls,3,'uniform draws do not call normal callback');
is(rnorm(0,rng=>$custom)->length,0,'zero count does not call normal callback');
is($calls,3,'callback count unchanged');
ok(!$custom->supports('state') && !$custom->supports('checkpoint'),
    'callback state is not serializable');
for my $method (qw(state checkpoint copy)) {
    eval { $custom->$method() };
    isa_ok($@,'X::Rmath::Unsupported');
}
for my $bad (undef,[],NaN,Inf,-Inf,'not numeric') {
    my $r = Math::Rmath::RNG->new(normal_kind=>'user-supplied',normal=>sub { $bad });
    eval { rnorm(1,rng=>$r) };
    isa_ok($@,'X::Rmath::InvalidArgument');
    is(runif(1)->length,1,'callback validation releases Mathlib lock');
}
my $throwing = Math::Rmath::RNG->new(normal_kind=>'user-supplied',
    normal=>sub { die "normal callback failed\n" });
eval { rgamma(3,shape=>2,rng=>$throwing) };
like($@,qr/normal callback failed/,'dependent distribution propagates callback exception');
is(rnorm(1)->length,1,'kernel failure releases native lock');
my $recursive = Math::Rmath::RNG->new(normal_kind=>'user-supplied',
    normal=>sub { rnorm(1)->to_scalar });
eval { rnorm(1,rng=>$recursive) };
like("$@",qr/Reentrant/,'normal callback recursion rejected');
my $means = mv(0,0);
my $mutating = Math::Rmath::RNG->new(normal_kind=>'user-supplied',normal=>sub {
    $means->set(indices=>1,values=>99);
    return .25;
});
is_deeply(rnorm(2,mean=>$means,rng=>$mutating)->to_arrayref,[.25,.25],
    'normal callbacks cannot mutate future kernel parameters');
my $both = Math::Rmath::RNG->new(kind=>'user-supplied',uniform=>sub { .5 },
    normal_kind=>'user-supplied',normal=>sub { -2 });
is_deeply(runif(2,rng=>$both)->to_arrayref,[.5,.5],'independent uniform callback');
is_deeply(rnorm(2,rng=>$both)->to_arrayref,[-2,-2],'independent normal callback');
$both->normal_kind('Inversion');
my $uniform_only = Math::Rmath::RNG->new(kind=>'user-supplied',uniform=>sub { .5 });
is_deeply(rnorm(2,rng=>$both)->to_arrayref,rnorm(2,rng=>$uniform_only)->to_arrayref,
    'switch from callback to built-in normal');
my $callback_switch = Math::Rmath::RNG->new(seed=>7);
is($callback_switch->normal_kind('user-supplied',normal=>sub { -1 }),
    'user-supplied','object setter installs normal callback');
is(rnorm(1,rng=>$callback_switch)->to_scalar,-1,'installed callback used');
for my $operation (qw(set_seed normal_kind next_stream state)) {
    my $r;
    $r = Math::Rmath::RNG->new(kind=>"L'Ecuyer-CMRG",
        normal_kind=>'user-supplied',normal=>sub {
            if ($operation eq 'set_seed') { $r->set_seed(3) }
            elsif ($operation eq 'normal_kind') { $r->normal_kind('Inversion') }
            elsif ($operation eq 'next_stream') { $r->next_stream }
            else { $r->state([10407,1,2,3,4,5,6]) }
            return 0;
        });
    eval { rnorm(1,rng=>$r) };
    like("$@",qr/inside an RNG callback/,"reject $operation during callback");
    is(runif(1)->length,1,'lock released after prohibited callback mutation');
    $r->normal_kind('Inversion'); # release self-capturing test closure
}
for my $args (
    [normal=>sub { 0 }], [normal_kind=>'user-supplied'],
    [normal_kind=>'Inversion',normal=>sub { 0 }],
    [normal_kind=>'unknown'],
) {
    eval { Math::Rmath::RNG->new(@$args) };
    isa_ok($@,'X::Rmath::InvalidArgument');
}
for my $header (300,4203,10303,20203,10603,10299) {
    my $state = [@$integer_state];
    $state->[0] = $header;
    eval { Math::Rmath::RNG->new(seed=>$state) };
    isa_ok($@,'X::Rmath::InvalidArgument');
}
done_testing;
