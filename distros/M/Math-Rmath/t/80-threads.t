use v5.36;
use Config;
use Test::More;
BEGIN {
    plan skip_all => 'Perl was not built with ithreads' unless $Config{useithreads};
}
use threads;
use Math::Rmath;
set_seed(123);
my @threads = map {
    threads->create(sub {
        set_seed(42);
        my $r = Math::Rmath::RNG->new(seed=>42);
        my $sample = rnorm(5000,rng=>$r);
        return $sample->sum->to_scalar;
    });
} 1..3;
my @sums = map { $_->join } @threads;
is($sums[0],$sums[1],'independent ithread contexts reproduce seeded stream');
is($sums[1],$sums[2],'native RNG kernels serialized safely');
cmp_ok(abs(rnorm(1)->to_scalar - (-.5604756465522126)),'<',1e-14,'child interpreters leave parent RNG untouched');
done_testing;
