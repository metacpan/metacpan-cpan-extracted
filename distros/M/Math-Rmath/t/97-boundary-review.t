use v5.36;
use Test::More;
use Math::Rmath;

for my $case (
    [1e-300,0,1e-300],
    [0,1e-300,-1e-300],
    [-1e-300,-2e-300,1e-300],
) {
    my ($from,$to,$by) = @$case;
    eval { seq($from,$to,by=>$by) };
    ok(ref($@) && $@->isa('X::Rmath::InvalidArgument'),
        'wrong sequence direction rejected even when a sign product underflows');
}
is_deeply(seq(0,2e-300,by=>1e-300)->to_arrayref,[0,1e-300,2e-300],
    'valid tiny ascending step');
is_deeply(seq(2e-300,0,by=>-1e-300)->to_arrayref,[2e-300,1e-300,0],
    'valid tiny descending step');

my $v = mv(1,2,3);
my $formatted = eval { "values=$v!" };
is($@,'','ordinary interpolation does not throw');
is($formatted,'values=MathVector(1, 2, 3)!','prefix and suffix interpolation');
is(eval { 'values=' . $v },'values=MathVector(1, 2, 3)','left concatenation');
is(eval { $v . '!' },'MathVector(1, 2, 3)!','right concatenation');
my $other = mv(4);
is(eval { $v . $other },'MathVector(1, 2, 3)MathVector(4)','two-vector concatenation');
is(eval { "\x{3bc}=$v" },"\x{3bc}=MathVector(1, 2, 3)",'Unicode prefix remains intact');
eval { my $truth = $v ? 1 : 0 };
ok(ref($@) && $@->isa('X::Rmath::InvalidArgument'),
    'string support does not enable ambiguous vector truth');

# A callback must not change parameters of a composite public random call,
# including divisions and later internal draws after the first callback.
for my $case (
    ['rt',{df=>8,ncp=>1}],
    ['rf',{df1=>8,df2=>12,ncp=>1}],
    ['rbeta',{shape1=>2,shape2=>3,ncp=>1}],
) {
    my ($name,$parameters) = @$case;
    my %vectors = map { $_=>mv($parameters->{$_}) } keys %$parameters;
    my $rng = Math::Rmath::RNG->new(seed=>123,normal_kind=>'user-supplied',
        normal=>sub {
            $_->set(indices=>0,values=>100) for values %vectors;
            return .25;
        });
    my $control = Math::Rmath::RNG->new(seed=>123,
        normal_kind=>'user-supplied',normal=>sub { .25 });
    no strict 'refs';
    my $f = \&{"Math::Rmath::$name"};
    my @mutable = map { ($_,$vectors{$_}) } keys %vectors;
    my @original = map { ($_,$parameters->{$_}) } keys %$parameters;
    my $actual = $f->(3,@mutable,rng=>$rng)->to_arrayref;
    my $expected = $f->(3,@original,rng=>$control)->to_arrayref;
    is_deeply($actual,$expected,"$name snapshots parameters for the entire public call");
    ok(!grep($_->at(0) != 100,values %vectors),'callback external side effects remain visible');
}

for my $case (
    sub { runif(0,min=>2,max=>1) },
    sub { rhyper(0,m=>1,n=>1,k=>3) },
    sub { rwilcox(0,m=>2147483647,n=>2147483647) },
) {
    my $rng = Math::Rmath::RNG->new(seed=>123,normal_kind=>'Box-Muller');
    local $Math::Rmath::RNG = $rng;
    rnorm(1);
    my $before = $rng->checkpoint;
    eval { $case->() };
    ok(ref($@) && $@->isa('X::Rmath::InvalidArgument'),
        'zero draws still validate cross-parameter constraints');
    is_deeply($rng->checkpoint,$before,'failed validation preserves complete RNG state');
}
for my $call (
    sub { dunif([],min=>2,max=>1) },
    sub { dhyper([],m=>1,n=>1,k=>3) },
    sub { dwilcox([],m=>50000,n=>50000) },
) {
    eval { $call->() };
    ok(ref($@) && $@->isa('X::Rmath::InvalidArgument'),
        'empty observations do not bypass named-parameter cross checks');
}
is_deeply(runif(0,min=>[],max=>1)->to_arrayref,[],
    'empty parameter vector has no cross-parameter pairs');
eval { runif(0,min=>[0,0],max=>[1,1,1]) };
ok(ref($@) && $@->isa('X::Rmath::InvalidArgument'),
    'zero-draw cross-parameter vectors must recycle exactly');

# Analytical oracles: R 4.6.2 itself overflows b-a for this finite interval.
my @bounds = (min=>-1e308,max=>1e308);
is_deeply(punif([-Inf,-1e308,-5e307,0,5e307,1e308,Inf],@bounds)->to_arrayref,
    [0,0,.25,.5,.75,1,1],'wide uniform CDF remains correctly scaled');
is_deeply(punif([-1e308,0,1e308],@bounds,lower_tail=>0)->to_arrayref,
    [1,.5,0],'wide uniform survival probabilities');
is_deeply(qunif([0,.25,.5,.75,1],@bounds)->to_arrayref,
    [-1e308,-5e307,0,5e307,1e308],'wide uniform quantiles stay inside support');
is_deeply(qunif([0,.5,1],@bounds,lower_tail=>0)->to_arrayref,
    [1e308,0,-1e308],'wide uniform upper-tail quantiles');
is(qunif(-Inf,@bounds,log_p=>1)->to_scalar,-1e308,'log probability negative infinity endpoint');
is(qunif(0,@bounds,log_p=>1)->to_scalar,1e308,'log probability zero endpoint');
cmp_ok(abs(dunif(0,@bounds)->to_scalar/5e-309-1),'<',1e-14,
    'wide uniform density is a representable subnormal, not zero');
cmp_ok(abs(dunif(0,@bounds,log=>1)->to_scalar-(-log(1e308)-log(2))),'<',1e-12,
    'wide uniform log density stays finite');
is(dunif(Inf,@bounds)->to_scalar,0,'wide uniform density outside support');
cmp_ok(abs(punif(0,@bounds,log_p=>1)->to_scalar-log(.5)),'<',1e-15,
    'wide uniform log CDF');
for my $u (.25,.5,.75) {
    my $r = Math::Rmath::RNG->new(kind=>'user-supplied',uniform=>sub { $u });
    is(runif(1,@bounds,rng=>$r)->to_scalar,(1-$u)*-1e308+$u*1e308,
        'wide uniform random draw uses finite convex weights');
}
my $wide_rng = Math::Rmath::RNG->new(seed=>123);
my $unit_rng = $wide_rng->copy;
my $unit = runif(8,rng=>$unit_rng)->to_arrayref;
is_deeply(runif(8,@bounds,rng=>$wide_rng)->to_arrayref,
    [map { (1-$_)*-1e308+$_*1e308 } @$unit],'wide uniform preserves uniform-stream consumption');
is_deeply($wide_rng->state,$unit_rng->state,'wide adapter consumes exactly upstream draws');
for my $p (.1,.5,.9) {
    my $q = qunif(log($p),@bounds,log_p=>1)->to_scalar;
    cmp_ok(abs(punif($q,@bounds)->to_scalar-$p),'<',2e-16,'wide log quantile round trip');
}
subtest 'floor remainder at quotient and format boundaries' => sub {
    # Binary fractions have exact analytical remainders on both equal-width
    # and wider-long-double hosts. Neighbours straddle an integer quotient.
    my $below = 1-2**-53;
    my $above = 1+2**-52;
    for my $case (
        [$below,.25,.25-2**-53], [1,.25,0], [$above,.25,2**-52],
        [-$below,.25,2**-53], [-$above,.25,.25-2**-52],
        [$below,-.25,-2**-53], [$above,-.25,-.25+2**-52],
        [-$below,-.25,-.25+2**-53], [-$above,-.25,-2**-52],
        [5.5,2,1.5], [-5.5,2,.5], [5.5,-2,-.5], [-5.5,-2,-1.5],
        [2**-1073,2**-1074,0], [-2**-1074,2**-1073,2**-1074],
        [1,1e308,1], [-1,-1e308,-1], [-1,1e308,1e308],
        [1,-1e308,-1e308], [1e308,1e308,0], [-1e308,1e308,0],
    ) {
        my ($a,$b,$expected) = @$case;
        is((mv($a)%$b)->to_scalar,$expected,"$a modulo $b: analytical remainder");
    }
    # 1/.1 rounds to 10 as a double, although ten times the stored .1
    # exceeds 1. R's correction and ours can land near either endpoint
    # depending on LDBL_MANT_DIG and libm. Require the divisor's sign and
    # an endpoint distance <= 8*DBL_EPSILON*abs(b), not bitwise R equality.
    for my $a (1,-1) {
        for my $b (.1,-.1) {
            my $r = (mv($a)%$b)->to_scalar;
            my $u = defined($r) ? $r/($b < 0 ? -1 : 1) : NaN;
            my $bound = 8*2**-52*abs($b);
            ok($u >= 0 && $u <= abs($b) &&
                ($u <= $bound || abs($u-abs($b)) <= $bound),
                "$a modulo $b: tightly bounded quotient-boundary rounding")
                or diag("remainder=" . ($r // 'NA'));
        }
    }
    for my $case (
        [1,0], [0,0], [Inf,1], [-Inf,1], [Inf,Inf],
        [NaN,1], [1,NaN], [1,5e-324],
    ) {
        my ($a,$b) = @$case;
        ok((mv($a)%$b)->is_nan->to_scalar,"$a modulo $b is NaN (including quotient overflow)");
    }
    for my $case ([NA,1],[1,NA],[NA,NaN],[NaN,NA]) {
        ok(!defined((mv($case->[0])%$case->[1])->to_scalar),'modulo preserves NA over NaN');
    }
    for my $case ([1,Inf,1],[-1,-Inf,-1],[-1,Inf,Inf],[1,-Inf,-Inf],[0,Inf,0]) {
        is((mv($case->[0])%$case->[1])->to_scalar,$case->[2],
            'finite modulo infinite divisor preserves signed floor semantics');
    }
};

subtest 'maximum-shifted log sums without a wider long double assumption' => sub {
    # Analytical identities avoid exp(1000), sum overflow, and R as an
    # unqualified bitwise oracle. The bounds cover double-width libm and
    # accumulation rounding, not just the host's wider intermediates.
    my $max = 1.7976931348623157e308;
    for my $case (
        [[1000,1000],1000+log(2)],
        [[-1000,-1000],-1000+log(2)],
        [[$max,$max],$max], [[-$max,-$max],-$max],
        [[$max,-$max],$max], [[-$max,0],0],
        [[0,-1000],0], [[0,-37],log1p(exp(-37))->to_scalar],
        [[0,-log(2),-log(4)],log(1.75)],
        [[-log(2),-log(2)],0],
        [[(1000) x 4096],1000+log(4096)],
        # Sequential double-width addition may round once for each tail.
        [[0,(-20) x 1024],log1p(1024*exp(-20))->to_scalar,(1024+8)*2**-52],
    ) {
        my ($input,$expected,$bound) = @$case;
        $bound //= 8*2**-52;
        my $actual = mv($input)->logspace_sum->to_scalar;
        ok(defined($actual) && $actual == $actual && abs($actual) <= $max,
            'finite log inputs produce a finite, nonmissing log sum');
        # Divide first: forming a relative error by subtraction could itself
        # overflow at DBL_MAX. For small answers use a few double epsilons.
        my $error = abs($expected) > 1 ?
            abs($actual/$expected-1) : abs($actual-$expected);
        cmp_ok($error,'<=',$bound,'finite log sum satisfies analytical error bound')
            or diag("n=".@$input." expected=$expected actual=".($actual // 'NA'));
    }
    for my $case (
        [[], -Inf], [[-Inf,-Inf],-Inf], [[Inf,-Inf],Inf],
        [[0,-Inf],0], [[NA,NaN],-Inf,1], [[NA,NaN,-Inf],-Inf,1],
    ) {
        my ($input,$expected,$missing) = @$case;
        for my $remove ($missing ? (1) : (0,1)) {
            is(mv($input)->logspace_sum(na_rm=>$remove)->to_scalar,$expected,
                "log sum has the analytical identity (na_rm=$remove)");
        }
    }
    cmp_ok(abs(mv(NA,NaN,1000,1000)->logspace_sum(na_rm=>true)->to_scalar
        -(1000+log(2))),'<=',8*2**-52*1001,
        'removing NA and NaN keeps the bounded finite log sum');
    for my $input ([NA,NaN,Inf],[Inf,NaN,NA],[NA,-Inf]) {
        ok(!defined(mv($input)->logspace_sum->to_scalar),'NA takes precedence in log sum');
    }
    for my $input ([NaN,Inf],[Inf,NaN],[NaN,-Inf]) {
        ok(mv($input)->logspace_sum->is_nan->to_scalar,'NaN takes precedence over infinity');
    }
};
done_testing;
