use 5.016;
use strict;
use warnings;
use Test::More;
use PDL::LiteF;
use PDL::ML::Explain qw(
    permutation_importance
    sampled_shapley
    integrated_gradients
);

# Linear model: y = 3*x0 + 0*x1
# X layout is (n_features, n_samples) = (2, 10)
my $X = pdl([
    [0, 1, 2, 3, 4, 5, 6, 7, 8, 9],
    [5, 2, 8, 1, 9, 0, 3, 7, 4, 6],
])->transpose->sever;
my $y = (3 * $X->slice('(0),:'))->sever;

my $model = sub {
    my ($Xin) = @_;
    return (3 * $Xin->slice('(0),:'))->sever;
};

# permutation_importance with MSE (lower is better)
my $imp1 = permutation_importance($model, $X, $y,
    metric => 'mse', higher_is_better => 0, n_repeats => 8, seed => 42);
my $imp2 = permutation_importance($model, $X, $y,
    metric => 'mse', higher_is_better => 0, n_repeats => 8, seed => 42);

is($imp1->{baseline_score}, 0, 'baseline MSE is 0');
ok($imp1->{importances_mean}->at(0) > 10, 'feature 0 has high permutation importance');
is($imp1->{importances_mean}->at(1), 0, 'irrelevant feature 1 has 0 importance');
is($imp1->{importances_mean}->at(0), $imp2->{importances_mean}->at(0), 'deterministic with same seed');

# Multi-class 2D model output requires target_class
my $mc_model = sub {
    my ($Xin) = @_;
    my $n = $Xin->dim(1);
    my $out = zeroes(2, $n);
    $out->slice('(0),:') .= $Xin->slice('(0),:');
    $out->slice('(1),:') .= 2 * $Xin->slice('(1),:');
    return $out;
};
ok(!eval { permutation_importance($mc_model, $X, $y); 1 },
    'croaks on 2D model output without target_class');
my $imp_mc = permutation_importance($mc_model, $X, $y,
    metric => 'mse', higher_is_better => 0, target_class => 0, n_repeats => 3, seed => 7);
ok($imp_mc->{importances_mean}->at(0) > 0, 'works with target_class on 2D output');

# sampled_shapley
my $bg = zeroes(2, 4);
my $x  = pdl([4.0, 5.0]);
my $phi = sampled_shapley($model, $x, $bg, n_samples => 32, seed => 123);
ok(abs($phi->at(0) - 12.0) < 1e-6, 'Shapley attribution for x0 is 3*4 = 12');
ok(abs($phi->at(1) - 0.0) < 1e-6, 'Shapley attribution for irrelevant x1 is 0');

# integrated_gradients for f(x) = x0^2 + 2*x1 -> grad = [2*x0, 2]
my $grad_fn = sub {
    my ($pt) = @_;
    return pdl([ 2 * $pt->at(0), 2.0 ]);
};
my $ig = integrated_gradients($grad_fn, pdl([3.0, 4.0]), pdl([0.0, 0.0]), steps => 100);
ok(abs($ig->at(0) - 9.0) < 1e-3, 'IG for x0^2 from 0 to 3 is ~9');
ok(abs($ig->at(1) - 8.0) < 1e-6, 'IG for 2*x1 from 0 to 4 is 8');

ok(!eval { integrated_gradients($grad_fn, pdl([1, 2]), pdl([0, 0]), steps => 0); 1 },
    'integrated_gradients croaks on steps < 1');

done_testing;
