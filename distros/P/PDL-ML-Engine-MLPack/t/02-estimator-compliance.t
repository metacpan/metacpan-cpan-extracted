use strict;
use warnings;
use Test::More;
use Test::PDL::ML;
use PDL::LiteF;
use PDL::ML::Engine::MLPack;

# True relation: y = 1 + 2*x1 + 3*x2
my $X_train = double([
    [1, 0],
    [0, 1],
    [1, 1],
    [2, 1],
    [1, 2],
    [2, 2],
]);
my $y_train = double([3, 4, 6, 8, 9, 11]);

my $X_test = double([
    [3, 1],
    [0, 2],
]);
my $y_expected = double([10, 7]);

is_estimator_compliant(
    'PDL::ML::Engine::MLPack',
    X        => $X_train,
    y        => $y_train,
    X_test   => $X_test,
    new_opts => { lambda => 0.0 },
    ext      => '.bin',
);

my $est   = PDL::ML::Engine::MLPack->new(lambda => 0.0)->fit($X_train, $y_train);
my $preds = $est->predict($X_test);
ok(all(abs($preds - $y_expected) < 1e-6), 'Out-of-sample OLS predictions match y = 1 + 2*x1 + 3*x2');

done_testing();
