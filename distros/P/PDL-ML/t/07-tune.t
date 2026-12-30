use 5.016;
use strict;
use warnings;
use Test::More;
use PDL::LiteF;
use PDL::ML::Tune qw(
    cross_validate
    grid_search
    random_search
);

{
    package Local::ThreshEst;
    sub new {
        my ($class, $params) = @_;
        return bless { thresh => $params->{thresh} // 0.0 }, $class;
    }
    sub fit {
        my ($self, $X, $y) = @_;
        return $self;
    }
    sub predict {
        my ($self, $X) = @_;
        return ($X->slice('(0),:') >= $self->{thresh})->long->sever;
    }
}

my $X = pdl([ [ -5, -4, -3, -2, -1, 1, 2, 3, 4, 5 ] ])->transpose->sever;
my $y = pdl([ 0, 0, 0, 0, 0, 1, 1, 1, 1, 1 ])->long;

my $factory = sub {
    my ($params) = @_;
    return Local::ThreshEst->new($params);
};

# cross_validate: kfold, stratified, time_series, custom splitter
my $cv_kf = cross_validate($factory, $X, $y, cv => 'kfold', n_splits => 5, params => { thresh => 0 });
is(scalar @{ $cv_kf->{scores} }, 5, 'kfold produces 5 fold scores');
is($cv_kf->{mean}, 1, 'perfect threshold achieves 1.0 accuracy');

my $cv_st = cross_validate($factory, $X, $y, cv => 'stratified', n_splits => 5, shuffle => 1, seed => 42, params => { thresh => 0 });
is($cv_st->{mean}, 1, 'stratified CV achieves 1.0 accuracy');

my $cv_ts = cross_validate($factory, $X, $y, cv => 'time_series', n_splits => 3, gap => 1, params => { thresh => 0 });
is(scalar @{ $cv_ts->{scores} }, 3, 'time_series produces 3 folds');
ok(!eval { cross_validate($factory, $X, $y, cv => 'time_series', shuffle => 1); 1 },
    'time_series with shuffle => 1 croaks');

ok(!eval { cross_validate($factory, $X, $y, cv => 'kfold', splitter => sub {}); 1 },
    'passing both cv and splitter croaks');
ok(!eval { cross_validate($factory, $X, $y, metric => 'accuracy', scorer => 'mse'); 1 },
    'passing both metric and scorer croaks');

# grid_search
my $gs = grid_search($factory, { thresh => [-10, 0, 10] }, $X, $y, cv => 'kfold', n_splits => 5);
is($gs->{best_params}{thresh}, 0, 'grid_search selects optimal threshold 0');
is($gs->{best_score}, 1, 'grid_search best_score is 1');
is(scalar @{ $gs->{trials} }, 3, 'grid_search evaluated all 3 combinations');

# higher_is_better => 0
my $gs_mse = grid_search($factory, { thresh => [-10, 0, 10] }, $X, $y,
    metric => 'mse', higher_is_better => 0, cv => 'kfold', n_splits => 5);
is($gs_mse->{best_params}{thresh}, 0, 'grid_search minimizes MSE when higher_is_better => 0');
is($gs_mse->{best_score}, 0, 'best MSE is 0');

ok(!eval { grid_search($factory, { thresh => [] }, $X, $y); 1 },
    'grid_search croaks on empty value list');

# random_search determinism
my $space = {
    thresh => { type => 'uniform', low => -2.0, high => 2.0 },
    step   => { type => 'int', low => 1, high => 5 },
    lr     => { type => 'log_uniform', low => 1e-3, high => 1e-1 },
};
my $rs1 = random_search($factory, $space, $X, $y, n_iter => 6, seed => 99, n_splits => 5);
my $rs2 = random_search($factory, $space, $X, $y, n_iter => 6, seed => 99, n_splits => 5);
is_deeply($rs1->{best_params}, $rs2->{best_params}, 'random_search is deterministic with same seed');
is(scalar @{ $rs1->{trials} }, 6, 'random_search ran 6 iterations');

done_testing;
