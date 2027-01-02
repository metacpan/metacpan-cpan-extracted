package PDL::ML::Tune;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);
use Exporter qw(import);
use PDL::LiteF;
use Scalar::Util qw(blessed looks_like_number);

our $VERSION = '0.010';

our @EXPORT_OK = qw(
    cross_validate
    grid_search
    random_search
);

my $INF = 9**9**9;

sub _is_finite {
    my ($x) = @_;
    return defined($x) && looks_like_number($x) && $x == $x && $x != $INF && $x != -$INF;
}

sub _make_rng {
    my ($seed) = @_;
    my $state = (defined $seed ? int($seed) : 42) & 0xFFFFFFFF;
    $state = 0x6D2B79F5 if $state == 0;
    return sub {
        $state ^= (($state << 13) & 0xFFFFFFFF);
        $state ^= ($state >> 17);
        $state ^= (($state << 5) & 0xFFFFFFFF);
        $state &= 0xFFFFFFFF;
        return $state;
    };
}

sub _rng_float {
    my ($rng) = @_;
    return $rng->() / 4294967296.0;
}

sub _shuffle_in_place {
    my ($arr, $rng) = @_;
    for (my $i = $#{$arr}; $i > 0; $i--) {
        my $j = $rng->() % ($i + 1);
        @{$arr}[$i, $j] = @{$arr}[$j, $i];
    }
    return;
}

sub _score_predictions {
    my ($y_true, $y_pred, $metric) = @_;
    my $val;
    if (ref($metric) eq 'CODE') {
        $val = $metric->($y_true, $y_pred);
    }
    elsif ($metric eq 'accuracy') {
        $val = ($y_true == $y_pred)->double->avg;
    }
    elsif ($metric eq 'mse') {
        my $diff = $y_true->double - $y_pred->double;
        $val = ($diff * $diff)->avg;
    }
    elsif ($metric eq 'mae') {
        $val = ($y_true->double - $y_pred->double)->abs->avg;
    }
    else {
        croak "Unknown metric '$metric'";
    }
    croak 'Metric returned NaN or Inf' unless _is_finite($val);
    return $val;
}

sub _build_folds {
    my ($X, $y, %opts) = @_;
    if (exists $opts{cv} && exists $opts{splitter}) {
        croak 'Pass either cv or splitter, not both';
    }
    my $cv = exists $opts{cv}
        ? $opts{cv}
        : (exists $opts{splitter} ? $opts{splitter} : 'kfold');

    if (ref($cv) eq 'CODE') {
        my $folds = $cv->($X, $y);
        croak 'splitter callback must return a non-empty arrayref of { train, test } hashrefs'
            unless ref($folds) eq 'ARRAY' && @{$folds};
        return $folds;
    }

    my $n_samples = $X->dim(1);
    my $n_splits  = exists $opts{n_splits} ? $opts{n_splits} : 5;
    my $shuffle   = exists $opts{shuffle}  ? $opts{shuffle}  : 0;
    my $seed      = exists $opts{seed}     ? $opts{seed}     : 42;

    croak 'n_splits must be an integer'
        unless defined($n_splits) && looks_like_number($n_splits) && $n_splits == int($n_splits);

    if ($cv eq 'time_series') {
        croak 'shuffle => 1 is not allowed with cv => \'time_series\'' if $shuffle;
        croak 'n_splits must be >= 1 for time_series' unless $n_splits >= 1;
        my $gap = exists $opts{gap} ? $opts{gap} : 0;
        croak 'gap must be an integer >= 0'
            unless defined($gap) && looks_like_number($gap) && $gap == int($gap) && $gap >= 0;

        my $test_size = int($n_samples / ($n_splits + 1));
        croak 'Not enough samples for time_series split' unless $test_size >= 1;

        my @folds;
        for my $k (1 .. $n_splits) {
            my $test_start = $n_samples - ($n_splits - $k + 1) * $test_size;
            my $test_end   = $test_start + $test_size - 1;
            my $train_end  = $test_start - $gap - 1;
            croak 'Not enough samples for time_series split with requested gap'
                if $train_end < 0;
            push @folds, {
                train => [ 0 .. $train_end ],
                test  => [ $test_start .. $test_end ],
            };
        }
        return \@folds;
    }

    croak 'n_splits must be >= 2' unless $n_splits >= 2;
    croak 'n_splits cannot exceed number of samples' if $n_splits > $n_samples;

    my $rng = _make_rng($seed);

    if ($cv eq 'kfold') {
        my @idx = (0 .. $n_samples - 1);
        _shuffle_in_place(\@idx, $rng) if $shuffle;

        my @buckets = map { [] } (1 .. $n_splits);
        for my $i (0 .. $#idx) {
            push @{ $buckets[$i % $n_splits] }, $idx[$i];
        }
        my @folds;
        for my $k (0 .. $n_splits - 1) {
            my @test  = @{ $buckets[$k] };
            my @train = map { @{ $buckets[$_] } } grep { $_ != $k } (0 .. $n_splits - 1);
            push @folds, { train => \@train, test => \@test };
        }
        return \@folds;
    }

    if ($cv eq 'stratified') {
        my @y_list = $y->flat->list;
        my %by_class;
        for my $i (0 .. $#y_list) {
            push @{ $by_class{$y_list[$i]} ||= [] }, $i;
        }
        my @buckets = map { [] } (1 .. $n_splits);
        for my $cls (sort keys %by_class) {
            my @cidx = @{ $by_class{$cls} };
            croak "Class '$cls' has fewer samples than n_splits ($n_splits)"
                if @cidx < $n_splits;
            _shuffle_in_place(\@cidx, $rng) if $shuffle;
            for my $i (0 .. $#cidx) {
                push @{ $buckets[$i % $n_splits] }, $cidx[$i];
            }
        }
        my @folds;
        for my $k (0 .. $n_splits - 1) {
            my @test  = @{ $buckets[$k] };
            my @train = map { @{ $buckets[$_] } } grep { $_ != $k } (0 .. $n_splits - 1);
            push @folds, { train => \@train, test => \@test };
        }
        return \@folds;
    }

    croak "Unknown cv strategy '$cv'";
}

sub _validate_xy {
    my ($X, $y) = @_;
    croak 'X must be a 2D (n_features, n_samples) PDL ndarray'
        unless blessed($X) && $X->isa('PDL') && $X->ndims == 2;
    croak 'y must be a 1D (n_samples) PDL ndarray'
        unless blessed($y) && $y->isa('PDL') && $y->ndims == 1;
    croak 'X and y must have the same number of samples'
        unless $X->dim(1) == $y->dim(0) && $X->dim(1) >= 2;
    return;
}

sub _resolve_metric {
    my (%opts) = @_;
    if (exists $opts{metric} && exists $opts{scorer}) {
        croak 'Pass either metric or scorer, not both';
    }
    return exists $opts{metric}
        ? $opts{metric}
        : (exists $opts{scorer} ? $opts{scorer} : 'accuracy');
}

sub cross_validate {
    my ($factory, $X, $y, %opts) = @_;
    croak 'factory must be a coderef' unless ref($factory) eq 'CODE';
    _validate_xy($X, $y);

    my $metric = _resolve_metric(%opts);
    my $params = exists $opts{params} ? $opts{params} : {};
    my $folds  = _build_folds($X, $y, %opts);

    my @scores;
    for my $fold (@{$folds}) {
        my $tr_idx = pdl($fold->{train})->long;
        my $te_idx = pdl($fold->{test})->long;

        my $X_tr = $X->dice_axis(1, $tr_idx)->sever;
        my $y_tr = $y->index($tr_idx)->sever;
        my $X_te = $X->dice_axis(1, $te_idx)->sever;
        my $y_te = $y->index($te_idx)->sever;

        my $est = $factory->({ %{$params} });
        croak 'factory must return an object with fit() and predict()'
            unless blessed($est) && $est->can('fit') && $est->can('predict');

        $est->fit($X_tr, $y_tr);
        my $pred  = $est->predict($X_te);
        my $score = _score_predictions($y_te, $pred, $metric);
        push @scores, $score;
    }

    my $n = scalar @scores;
    my $sum = 0.0;
    $sum += $_ for @scores;
    my $mean = $sum / $n;
    my $var = 0.0;
    $var += ($_ - $mean) * ($_ - $mean) for @scores;
    my $std = sqrt($var / $n);

    return {
        scores => \@scores,
        mean   => $mean,
        std    => $std,
    };
}

sub grid_search {
    my ($factory, $param_grid, $X, $y, %opts) = @_;
    croak 'factory must be a coderef' unless ref($factory) eq 'CODE';
    croak 'param_grid must be a hashref' unless ref($param_grid) eq 'HASH';
    _validate_xy($X, $y);

    my @keys = sort keys %{$param_grid};
    for my $k (@keys) {
        croak "param_grid value for '$k' must be a non-empty arrayref"
            unless ref($param_grid->{$k}) eq 'ARRAY' && @{ $param_grid->{$k} };
    }

    my @combos = ({});
    for my $k (@keys) {
        my @next;
        for my $c (@combos) {
            for my $v (@{ $param_grid->{$k} }) {
                push @next, { %{$c}, $k => $v };
            }
        }
        @combos = @next;
    }

    my $higher_is_better = exists $opts{higher_is_better} ? $opts{higher_is_better} : 1;
    my (@trials, $best_params, $best_score);

    for my $p (@combos) {
        my $res = cross_validate($factory, $X, $y, %opts, params => $p);
        my $trial = {
            params => { %{$p} },
            mean   => $res->{mean},
            std    => $res->{std},
            scores => $res->{scores},
        };
        push @trials, $trial;

        if (!defined $best_score
            || ($higher_is_better  && $res->{mean} > $best_score)
            || (!$higher_is_better && $res->{mean} < $best_score))
        {
            $best_score  = $res->{mean};
            $best_params = { %{$p} };
        }
    }

    return {
        best_params => $best_params,
        best_score  => $best_score,
        trials      => \@trials,
    };
}

sub _sample_param {
    my ($key, $spec, $rng) = @_;
    if (ref($spec) eq 'ARRAY') {
        croak "param_space choices for '$key' must be non-empty" unless @{$spec};
        return $spec->[ $rng->() % scalar(@{$spec}) ];
    }
    if (ref($spec) eq 'CODE') {
        return $spec->($rng);
    }
    if (ref($spec) eq 'HASH') {
        my $type = $spec->{type} // '';
        if ($type eq 'choice') {
            my $vals = $spec->{values};
            croak "param_space choice for '$key' must have non-empty values"
                unless ref($vals) eq 'ARRAY' && @{$vals};
            return $vals->[ $rng->() % scalar(@{$vals}) ];
        }
        my ($lo, $hi) = ($spec->{low}, $spec->{high});
        croak "param_space '$key' requires finite low and high"
            unless _is_finite($lo) && _is_finite($hi);
        if ($type eq 'uniform') {
            croak "uniform '$key' requires low < high" unless $lo < $hi;
            return $lo + _rng_float($rng) * ($hi - $lo);
        }
        if ($type eq 'log_uniform') {
            croak "log_uniform '$key' requires low > 0 and high > low"
                unless $lo > 0 && $hi > $lo;
            my ($llo, $lhi) = (log($lo), log($hi));
            return exp($llo + _rng_float($rng) * ($lhi - $llo));
        }
        if ($type eq 'int') {
            croak "int '$key' requires low <= high" unless $lo <= $hi;
            my $span = int($hi) - int($lo) + 1;
            return int($lo) + ($rng->() % $span);
        }
        croak "Unknown param_space type '$type' for '$key'";
    }
    croak "Invalid param_space spec for '$key'";
}

sub random_search {
    my ($factory, $param_space, $X, $y, %opts) = @_;
    croak 'factory must be a coderef' unless ref($factory) eq 'CODE';
    croak 'param_space must be a hashref' unless ref($param_space) eq 'HASH';
    _validate_xy($X, $y);

    my $n_iter = exists $opts{n_iter} ? $opts{n_iter} : 10;
    croak 'n_iter must be an integer >= 1'
        unless defined($n_iter) && looks_like_number($n_iter)
            && $n_iter == int($n_iter) && $n_iter >= 1;

    my $seed = exists $opts{seed} ? $opts{seed} : 42;
    my $rng  = _make_rng($seed);
    my @keys = sort keys %{$param_space};
    my $higher_is_better = exists $opts{higher_is_better} ? $opts{higher_is_better} : 1;

    my (@trials, $best_params, $best_score);
    for my $iter (1 .. $n_iter) {
        my %p;
        for my $k (@keys) {
            $p{$k} = _sample_param($k, $param_space->{$k}, $rng);
        }
        my $res = cross_validate($factory, $X, $y, %opts, params => \%p);
        my $trial = {
            params => { %p },
            mean   => $res->{mean},
            std    => $res->{std},
            scores => $res->{scores},
        };
        push @trials, $trial;

        if (!defined $best_score
            || ($higher_is_better  && $res->{mean} > $best_score)
            || (!$higher_is_better && $res->{mean} < $best_score))
        {
            $best_score  = $res->{mean};
            $best_params = { %p };
        }
    }

    return {
        best_params => $best_params,
        best_score  => $best_score,
        trials      => \@trials,
    };
}

1;
__END__

=head1 NAME

PDL::ML::Tune - Cross-validation and hyperparameter search for PDL::ML

=head1 SYNOPSIS

    use PDL::LiteF;
    use PDL::ML::Tune qw(cross_validate grid_search random_search);

    my $cv   = cross_validate($factory, $X, $y, cv => 'stratified', n_splits => 5);
    my $grid = grid_search($factory, { C => [0.1, 1, 10] }, $X, $y);
    my $rnd  = random_search($factory, { lr => { type => 'log_uniform', low => 1e-4, high => 1e-1 } }, $X, $y, n_iter => 8);

    # Subject-grouped cross-validation (keeping all samples of a subject in one fold)
    use PDL::ML::Dataset qw(group_split);
    my $gcv = cross_validate(
        $factory, $X, $y,
        metric   => 'mse',
        splitter => sub { group_split(@_, $groups, n_splits => 5) },
    );

=head1 DESCRIPTION

C<PDL::ML::Tune> provides self-contained cross-validation, grid search, and
random search over estimators implementing C<fit($X, $y)> and C<predict($X)>
with PDL's C<(n_features, n_samples)> layout and deterministic local PRNGs.

=head1 FUNCTIONS

=head2 cross_validate

=for ref

Evaluate an estimator factory across cross-validation folds.

=for usage

    my $res = cross_validate($factory, $X, $y,
        cv => 'kfold', n_splits => 5, metric => 'accuracy',
        shuffle => 0, seed => 42);

Supports C<kfold>, C<stratified>, C<time_series> (with C<gap>), or a custom
C<splitter> callback. Returns C<{ scores, mean, std }>.

=head2 grid_search

=for ref

Exhaustively search a Cartesian hyperparameter grid via cross-validation.

=for usage

    my $res = grid_search($factory, \%param_grid, $X, $y, %opts);

Iterates grid keys in sorted order for deterministic tie-breaking and returns
C<{ best_params, best_score, trials }>.

=head2 random_search

=for ref

Sample hyperparameter configurations from distributions or choice lists.

=for usage

    my $res = random_search($factory, \%param_space, $X, $y,
        n_iter => 10, seed => 42, %opts);

Supports arrayref choices, coderef samplers, and hashref distributions
(C<uniform>, C<log_uniform>, C<int>, C<choice>). Returns
C<{ best_params, best_score, trials }>.

=head1 AUTHOR

C.J. Collier E<lt>cjac@google.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Google LLC and contributors.

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
