use v5.36;
use Test::More;
use Math::Rmath;

for my $index (undef, 'garbage', '1foo', [], NaN, Inf, .5) {
    eval { mv(10,20)->at($index) };
    isa_ok($@,'X::Rmath::InvalidArgument','invalid indexing rejected before coercion');
}
is(mv(10,20)->at('1'),20,'valid numeric string index');
eval { mv(1,2,3)->quantile(type=>'7garbage') };
isa_ok($@,'X::Rmath::InvalidArgument','quantile type rejects trailing garbage');
is_deeply(mv(10,20,30)->slice('0:2:18446744073709551615')->to_arrayref,
    [10],'large positive slice stride does not wrap negative');
is_deeply(mv(10,20,30)->slice('2:0:-18446744073709551615')->to_arrayref,
    [30],'large negative slice stride is normalized safely');
is((mv(1)%Inf)->to_scalar,1,'finite modulo positive infinity');
is((mv(-1)%-Inf)->to_scalar,-1,'finite modulo negative infinity');
is((mv(-1)%Inf)->to_scalar,Inf,'opposite-sign infinite divisor');
# At this rounded quotient boundary a narrow long double may return zero.
# Both endpoints are checked tightly, not with an O(1) absolute tolerance.
my $decimal_remainder = (mv(1)%.1)->to_scalar;
ok(defined($decimal_remainder) && $decimal_remainder >= 0 &&
    $decimal_remainder <= .1 &&
    ($decimal_remainder <= 1e-15 || abs($decimal_remainder-.1) <= 1e-15),
    'decimal quotient boundary stays within a rounded remainder endpoint');
is(mv(5e-324,1e-323)->median->to_scalar,1e-323,'subnormal median rounds once');
cmp_ok(abs(mv(1e16,1e16+2,1e16+2)->var->to_scalar-4/3),
    '<',1e-14,'shifted variance retains small differences at large offset');
for my $call (
    sub { dwilcox(1,m=>2147483648,n=>1) },
    sub { rwilcox(1,m=>2147483647,n=>1) },
    sub { dwilcox(1,m=>50000,n=>50000) },
    sub { rsignrank(1,n=>2147483648) },
    sub { dsignrank(1,n=>46341) },
) {
    eval { $call->() };
    ok(ref($@) && $@->isa('X::Rmath'),'unsupported rank integer ranges rejected');
}

for my $bad (sub { die "callback-marker\n" }, sub { return 0 }, sub { return [] }) {
    my $rng = Math::Rmath::RNG->new(kind=>'user-supplied',uniform=>$bad);
    for my $draw (
        sub { rwilcox(1,m=>20,n=>3,rng=>$rng) },
        sub { rnorm(1,rng=>$rng) },
        sub { rmultinom(1,size=>10,prob=>[.3,.7],rng=>$rng) },
    ) {
        eval { $draw->() };
        ok($@,'callback failures remain catchable after kernel cleanup');
        is(dnorm(0)->length,1,'native lock released after callback failure');
    }
}

{
    my $rng = Math::Rmath::RNG->new(seed=>1234);
    for my $n (1..100) {
        my $input = runif($n,min=>-20,max=>20,rng=>$rng)->floor;
        my $ordered = $input->sort;
        my $expected = $n%2 ? $ordered->at(int($n/2)) :
            ($ordered->at($n/2-1)+$ordered->at($n/2))/2;
        is($input->median->to_scalar,$expected,"adversarial quickselect/order cross-check length $n");
    }
}

SKIP: {
    skip 'Linux non-sanitized resource-limit and RSS regression checks',3
        unless $^O eq 'linux' && !$ENV{RMATH_SANITIZED};
    my $code = q{
        eval { besselI(1,nu=>100000000) };
        die "allocation failure was not catchable" unless $@;
        die "lock stranded" unless dnorm(0)->length == 1;
        print "caught\n";
    };
    open my $pipe,'-|','sh','-c','ulimit -v 160000; exec "$@"',
        'rmath-limit',$^X,'-Mblib','-MMath::Rmath','-e',$code or die $!;
    my $text = do { local $/; <$pipe> };
    close $pipe;
    is($?,0,'native allocation failure does not terminate host');
    like($text,qr/caught/,'resource exception and subsequent math call succeeded');
    sub rss {
        open my $status,'<','/proc/self/status' or die $!;
        while (<$status>) { return $1 if /^VmRSS:\s+(\d+)/ }
        die 'RSS unavailable';
    }
    my $rng = Math::Rmath::RNG->new(kind=>'user-supplied',uniform=>sub { die "memory-marker\n" });
    for (1..3) { eval { rwilcox(1,m=>1000000,n=>1,rng=>$rng) } }
    my $before = rss();
    for (1..20) { eval { rwilcox(1,m=>1000000,n=>1,rng=>$rng) } }
    cmp_ok(rss()-$before,'<',16*1024,'repeated callback errors do not leak Wilcoxon scratch');
}
done_testing;
