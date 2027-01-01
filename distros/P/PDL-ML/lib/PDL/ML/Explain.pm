package PDL::ML::Explain;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);
use Exporter qw(import);
use PDL::LiteF;
use Scalar::Util qw(blessed looks_like_number);

our $VERSION = '0.009';

our @EXPORT_OK = qw(
    permutation_importance
    sampled_shapley
    integrated_gradients
);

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

sub _invoke_model {
    my ($model, $X, %opts) = @_;
    croak 'model is required' unless defined $model;

    my $raw;
    if (ref($model) eq 'CODE') {
        $raw = $model->($X);
    }
    elsif (blessed($model) && $model->can('predict')) {
        $raw = $model->predict($X);
    }
    elsif (blessed($model) && $model->can('run')) {
        $raw = $model->run($X);
    }
    else {
        croak 'model must be a coderef or an object implementing predict() or run()';
    }

    croak 'model must return a PDL ndarray'
        unless blessed($raw) && $raw->isa('PDL');

    my $n_samples = $X->dim(1);
    if ($raw->ndims == 2) {
        croak 'model returned 2D multi-class predictions; pass target_class => $idx'
            unless defined $opts{target_class};
        my $tc = $opts{target_class};
        croak 'target_class must be a valid class index'
            unless looks_like_number($tc) && $tc == int($tc) && $tc >= 0 && $tc < $raw->dim(0);
        croak 'model output sample count does not match input'
            unless $raw->dim(1) == $n_samples;
        return $raw->slice("($tc),:")->sever;
    }
    elsif ($raw->ndims == 1) {
        croak 'model output sample count does not match input'
            unless $raw->dim(0) == $n_samples;
        return $raw;
    }
    else {
        croak 'model must return a 1D (n_samples) or 2D (n_classes, n_samples) ndarray';
    }
}

sub _score_predictions {
    my ($y_true, $y_pred, $metric) = @_;
    if (ref($metric) eq 'CODE') {
        return $metric->($y_true, $y_pred);
    }
    if ($metric eq 'accuracy') {
        return ($y_true == $y_pred)->double->avg;
    }
    if ($metric eq 'mse') {
        my $diff = $y_true->double - $y_pred->double;
        return ($diff * $diff)->avg;
    }
    if ($metric eq 'mae') {
        return ($y_true->double - $y_pred->double)->abs->avg;
    }
    croak "Unknown metric '$metric'";
}

sub _as_1d_feature_vec {
    my ($v, $name) = @_;
    croak "$name must be a PDL ndarray"
        unless blessed($v) && $v->isa('PDL');
    if ($v->ndims == 1) {
        return $v;
    }
    if ($v->ndims == 2 && $v->dim(1) == 1) {
        return $v->slice(':, (0)')->sever;
    }
    croak "$name must be a 1D (n_features) or 2D (n_features, 1) ndarray";
}

sub permutation_importance {
    my ($model, $X, $y, %opts) = @_;
    croak 'X must be a 2D (n_features, n_samples) PDL ndarray'
        unless blessed($X) && $X->isa('PDL') && $X->ndims == 2;
    croak 'y must be a 1D (n_samples) PDL ndarray'
        unless blessed($y) && $y->isa('PDL') && $y->ndims == 1;

    my ($n_features, $n_samples) = $X->dims;
    croak 'X and y must have the same number of samples'
        unless $y->dim(0) == $n_samples && $n_samples >= 1;

    my $metric           = exists $opts{metric}           ? $opts{metric}           : 'accuracy';
    my $higher_is_better = exists $opts{higher_is_better} ? $opts{higher_is_better} : 1;
    my $n_repeats        = exists $opts{n_repeats}        ? $opts{n_repeats}        : 5;
    my $seed             = exists $opts{seed}             ? $opts{seed}             : 42;

    croak 'n_repeats must be an integer >= 1'
        unless defined($n_repeats) && looks_like_number($n_repeats)
            && $n_repeats == int($n_repeats) && $n_repeats >= 1;

    my $rng = _make_rng($seed);
    my $base_pred  = _invoke_model($model, $X, %opts);
    my $base_score = _score_predictions($y, $base_pred, $metric);

    my (@means, @stds);
    for my $f (0 .. $n_features - 1) {
        my @imps;
        for my $r (1 .. $n_repeats) {
            my @perm = (0 .. $n_samples - 1);
            for (my $i = $n_samples - 1; $i > 0; $i--) {
                my $j = $rng->() % ($i + 1);
                @perm[$i, $j] = @perm[$j, $i];
            }
            my $Xp = $X->copy;
            my $orig_row = $X->slice("($f),:")->sever;
            my $perm_idx = pdl(\@perm)->long;
            my $row_view = $Xp->slice("($f),:");
            $row_view .= $orig_row->index($perm_idx);

            my $pred  = _invoke_model($model, $Xp, %opts);
            my $score = _score_predictions($y, $pred, $metric);
            my $imp   = $higher_is_better ? ($base_score - $score) : ($score - $base_score);
            push @imps, $imp;
        }
        my $sum = 0.0;
        $sum += $_ for @imps;
        my $mean = $sum / $n_repeats;
        my $var = 0.0;
        $var += ($_ - $mean) * ($_ - $mean) for @imps;
        my $std = sqrt($var / $n_repeats);
        push @means, $mean;
        push @stds,  $std;
    }

    return {
        importances_mean => pdl(\@means),
        importances_std  => pdl(\@stds),
        baseline_score   => $base_score,
    };
}

sub sampled_shapley {
    my ($model, $x_in, $background, %opts) = @_;
    my $x = _as_1d_feature_vec($x_in, 'x');
    croak 'background must be a 2D (n_features, n_samples) PDL ndarray'
        unless blessed($background) && $background->isa('PDL') && $background->ndims == 2;

    my $n_features = $x->dim(0);
    my $n_bg       = $background->dim(1);
    croak 'background must have at least 1 sample' unless $n_bg >= 1;
    croak 'x and background must have matching n_features'
        unless $background->dim(0) == $n_features;

    my $n_samples = exists $opts{n_samples} ? $opts{n_samples} : 64;
    croak 'n_samples must be an integer >= 1'
        unless defined($n_samples) && looks_like_number($n_samples)
            && $n_samples == int($n_samples) && $n_samples >= 1;

    my $seed = exists $opts{seed} ? $opts{seed} : 42;
    my $rng  = _make_rng($seed);

    my @phi = (0.0) x $n_features;
    for my $s (1 .. $n_samples) {
        my $bg_idx = $rng->() % $n_bg;
        my @perm = (0 .. $n_features - 1);
        for (my $i = $n_features - 1; $i > 0; $i--) {
            my $j = $rng->() % ($i + 1);
            @perm[$i, $j] = @perm[$j, $i];
        }

        my $curr = $background->slice(":,($bg_idx)")->copy;
        my $prev_val = _invoke_model($model, $curr->dummy(1, 1), %opts)->at(0);
        for my $f (@perm) {
            $curr->set($f, $x->at($f));
            my $new_val = _invoke_model($model, $curr->dummy(1, 1), %opts)->at(0);
            $phi[$f] += ($new_val - $prev_val);
            $prev_val = $new_val;
        }
    }

    $_ /= $n_samples for @phi;
    return pdl(\@phi);
}

sub integrated_gradients {
    my ($grad_fn, $x_in, $base_in, %opts) = @_;
    croak 'grad_fn must be a coderef' unless ref($grad_fn) eq 'CODE';

    my $x        = _as_1d_feature_vec($x_in, 'x')->double;
    my $baseline = _as_1d_feature_vec($base_in, 'baseline')->double;
    my $n_features = $x->dim(0);
    croak 'x and baseline must have matching n_features'
        unless $baseline->dim(0) == $n_features;

    my $steps = exists $opts{steps} ? $opts{steps} : 50;
    croak 'steps must be an integer >= 1'
        unless defined($steps) && looks_like_number($steps)
            && $steps == int($steps) && $steps >= 1;

    my $diff = $x - $baseline;
    my $acc  = zeroes(double, $n_features);

    for my $k (0 .. $steps) {
        my $alpha = $k / $steps;
        my $pt    = $baseline + $alpha * $diff;
        my $grad  = $grad_fn->($pt);
        croak 'grad_fn must return a 1D (n_features) PDL ndarray'
            unless blessed($grad) && $grad->isa('PDL')
                && $grad->ndims == 1 && $grad->dim(0) == $n_features;
        my $w = ($k == 0 || $k == $steps) ? 0.5 : 1.0;
        $acc += $w * $grad->double;
    }

    return $diff * ($acc / $steps);
}

1;
__END__

=head1 NAME

PDL::ML::Explain - Model explainability and feature attribution for PDL::ML

=head1 SYNOPSIS

    use PDL::LiteF;
    use PDL::ML::Explain qw(permutation_importance sampled_shapley integrated_gradients);

    my $imp  = permutation_importance($model, $X, $y, n_repeats => 10, seed => 42);
    my $shap = sampled_shapley($model, $x, $background, n_samples => 64, seed => 42);
    my $ig   = integrated_gradients($grad_fn, $x, $baseline, steps => 50);

=head1 DESCRIPTION

C<PDL::ML::Explain> implements model-agnostic and gradient-based feature
attribution methods using PDL's column-major C<(n_features, n_samples)> layout
and deterministic local PRNGs.

=head1 FUNCTIONS

=head2 permutation_importance

=for ref

Compute permutation feature importance for a model on C<(n_features, n_samples)>.

=for usage

    my $res = permutation_importance($model, $X, $y,
        metric => 'accuracy', higher_is_better => 1,
        n_repeats => 5, seed => 42);

Accepts a coderef or an object implementing C<predict($X)> or C<run($X)>.
Returns a hashref with C<importances_mean>, C<importances_std> (1D PDL
ndarrays), and C<baseline_score>. Pass C<< target_class => $idx >> for 2D
multi-class model outputs.

=head2 sampled_shapley

=for ref

Estimate Shapley feature attributions via Monte Carlo permutation sampling.

=for usage

    my $phi = sampled_shapley($model, $x, $background,
        n_samples => 64, seed => 42);

C<$x> is a 1D C<(n_features)> (or 2D C<(n_features, 1)>) ndarray and
C<$background> is a 2D C<(n_features, n_bg)> ndarray. Returns a 1D
C<(n_features)> PDL ndarray of attributions.

=head2 integrated_gradients

=for ref

Compute Integrated Gradients attributions using trapezoidal quadrature.

=for usage

    my $ig = integrated_gradients($grad_fn, $x, $baseline, steps => 50);

Calls C<$grad_fn> at each interpolation step with a 1D C<(n_features)> ndarray
and integrates the returned 1D gradient ndarrays from C<$baseline> to C<$x>.

=head1 AUTHOR

C.J. Collier E<lt>cjac@google.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Google LLC and contributors.

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
