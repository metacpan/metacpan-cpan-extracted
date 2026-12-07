use v5.36;
use Test::More;
use Rmath qw(rnorm runif set_seed);
use Math::Rmath::RNG;
my $rng = Math::Rmath::RNG->new(seed=>42);
{
    local $Math::Rmath::RNG = $rng;
    set_seed(123);
    my $reference = Math::Rmath::RNG->new(seed=>123);
    is_deeply(rnorm(5)->to_arrayref,rnorm(5,rng=>$reference)->to_arrayref,'function compatibility namespace uses canonical scoped RNG');
}
ok(!exists $INC{'Rmath/RNG.pm'},'only the canonical RNG class is loaded');
done_testing;
