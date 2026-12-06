package PDL::Demos::XGBoost;

use strict;
use warnings;

sub info { ('xgboost', 'Gradient-boosted trees with XGBoost and PDL') }

my @demo = (
[comment => q|
Welcome to the PDL::ML::Engine::XGBoost demo!

PDL::ML::Engine::XGBoost trains and evaluates XGBoost gradient-boosted
decision trees directly from PDL ndarrays.
|],

[act => q|
use PDL;
use PDL::ML::Engine::XGBoost;

# Simple regression: y = 2*x0 + 3*x1
my $X = float([
    [1, 1], [2, 1], [1, 2], [2, 2],
    [3, 1], [1, 3], [3, 2], [2, 3],
]);
my $y = float(5, 7, 8, 10, 9, 11, 12, 13);

my $model = PDL::ML::Engine::XGBoost->train(
    $X, $y,
    params     => { objective => 'reg:squarederror', max_depth => 3, eta => 0.3 },
    num_rounds => 25,
);

my $preds = $model->predict($X);
print "Actual:    $y\n";
print "Predicted: $preds\n";
|],

[comment => q|
That's PDL::ML::Engine::XGBoost! See `perldoc PDL::ML::Engine::XGBoost`
for classification, model serialization, and feature importance.
|],
);

sub demo { @demo }

1;
