use strict;
use warnings;
use Test::More;
use Test::PDL::ML;
use PDL::LiteF;
use PDL::ML::Tune qw(cross_validate);
use PDL::ML::Engine::LibTorch::Trainer;

# 12 samples, 2 features: y = 1 + 2*x1 + 3*x2
my $X = float([
    [1, 0], [0, 1], [1, 1], [2, 1], [1, 2], [2, 2],
    [3, 0], [0, 3], [3, 1], [1, 3], [2, 3], [3, 2],
]);
my $y = float([3, 4, 6, 8, 9, 11, 7, 10, 10, 12, 14, 13]);

is_trainer_compliant(
    'PDL::ML::Engine::LibTorch::Trainer',
    X        => $X,
    y        => $y,
    new_opts => { lr => 0.1 },
    steps    => 15,
    seed_opt => 'seed',
);

is_estimator_compliant(
    'PDL::ML::Engine::LibTorch::Trainer',
    X        => $X,
    y        => $y,
    new_opts => { lr => 0.1, epochs => 30, seed => 42 },
    ext      => '.json',
);

my $cv = cross_validate(
    sub { PDL::ML::Engine::LibTorch::Trainer->new(lr => 0.1, epochs => 20, seed => 42) },
    $X, $y,
    cv               => 'kfold',
    n_splits         => 3,
    metric           => 'mse',
    higher_is_better => 0,
);
is(scalar(@{ $cv->{scores} }), 3, 'LibTorch::Trainer works with PDL::ML::Tune::cross_validate');
ok(defined($cv->{mean}) && $cv->{mean} >= 0, "cross_validate mean MSE finite ($cv->{mean})");

my $bad_X = $X->copy;
$bad_X->badflag(1);
$bad_X->setbadat(0, 0);
my $bad_tr = PDL::ML::Engine::LibTorch::Trainer->new(device => 'cpu', lr => 0.1);
eval { $bad_tr->train_step($bad_X, $y) };
like($@, qr/BAD values/, 'LibTorch::Trainer croaks on BAD input values');

done_testing();
