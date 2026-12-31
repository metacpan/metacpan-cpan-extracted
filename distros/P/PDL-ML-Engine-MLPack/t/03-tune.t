use strict;
use warnings;
use Test::More;
use PDL::LiteF;
use PDL::ML::Tune qw(cross_validate grid_search);
use PDL::ML::Engine::MLPack;

# 12 samples, 2 features: y = 1 + 2*x1 + 3*x2
my $X = double([
    [1, 0], [0, 1], [1, 1], [2, 1], [1, 2], [2, 2],
    [3, 0], [0, 3], [3, 1], [1, 3], [2, 3], [3, 2],
]);
my $y = double([3, 4, 6, 8, 9, 11, 7, 10, 10, 12, 14, 13]);

my $factory = sub {
    my ($params) = @_;
    return PDL::ML::Engine::MLPack->new(lambda => ($params->{lambda} // 0.0));
};

my $cv = cross_validate(
    $factory, $X, $y,
    cv               => 'kfold',
    n_splits         => 3,
    metric           => 'mse',
    higher_is_better => 0,
    params           => { lambda => 0.0 },
);
is(scalar(@{ $cv->{scores} }), 3, 'cross_validate ran 3 folds');
ok($cv->{mean} < 1e-6, "mean MSE near 0 ($cv->{mean})");

my $gs = grid_search(
    $factory,
    { lambda => [ 0.0, 1.0 ] },
    $X, $y,
    cv               => 'kfold',
    n_splits         => 3,
    metric           => 'mse',
    higher_is_better => 0,
);
is($gs->{best_params}{lambda}, 0.0, 'grid_search selected lambda=0.0 for noiseless OLS');

done_testing();
