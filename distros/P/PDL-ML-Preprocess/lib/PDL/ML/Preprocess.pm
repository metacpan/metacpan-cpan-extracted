package PDL::ML::Preprocess;

use 5.010;
use strict;
use warnings;
use Carp qw(croak);
use Exporter qw(import);
use PDL::Core ();
use PDL::Lite ();
use PDL::Transform ();
use PDL::Ufunc ();

our $VERSION   = '0.017';
our @EXPORT_OK = qw(
    train_test_split
    standard_scale
    minmax_scale
    l2_normalize
    one_hot_encode
    t_standardize
    t_minmax
    t_l2norm
    t_onehot
);

sub train_test_split {
    my ($X, $y, %opts) = @_;
    my $test_size = $opts{test_size} // 0.2;
    my $shuffle   = $opts{shuffle}   // 1;
    my $seed      = $opts{seed};

    my $n = $X->dim(-1);
    croak 'X and y must have matching sample counts'
        if defined $y && $y->dim(-1) != $n;

    my @idx = (0 .. $n - 1);
    if ($shuffle) {
        srand($seed) if defined $seed;
        for (my $i = $#idx; $i > 0; $i--) {
            my $j = int(rand($i + 1));
            @idx[$i, $j] = @idx[$j, $i];
        }
    }

    my $n_test = int($n * $test_size);
    $n_test = 1 if $n_test < 1 && $n > 1;
    my $n_train = $n - $n_test;

    my $tr = PDL::Core::pdl(PDL::long(), [ @idx[ 0 .. $n_train - 1 ] ]);
    my $te = PDL::Core::pdl(PDL::long(), [ @idx[ $n_train .. $n - 1 ] ]);

    my $X_tr = $X->dice_axis(-1, $tr);
    my $X_te = $X->dice_axis(-1, $te);
    return ($X_tr, $X_te) unless defined $y;

    my $y_tr = $y->dice_axis(-1, $tr);
    my $y_te = $y->dice_axis(-1, $te);
    return ($X_tr, $X_te, $y_tr, $y_te);
}

sub standard_scale {
    my ($X, %opts) = @_;
    my $eps  = defined($opts{eps})  ? $opts{eps}  : 1e-8;
    my $mean = defined($opts{mean}) ? $opts{mean} : $X->transpose->average;
    my $diff = $X - $mean;
    my $std  = defined($opts{std})  ? $opts{std}  : sqrt(($diff * $diff)->transpose->average);
    my $denom = $std->copy;
    $denom->where($denom <= $eps) .= 1.0;
    my $scaled = $diff / $denom;
    return wantarray ? ($scaled, $mean, $denom) : $scaled;
}

sub minmax_scale {
    my ($X, %opts) = @_;
    my $min = defined($opts{min}) ? $opts{min} : $X->transpose->minimum;
    my $max = defined($opts{max}) ? $opts{max} : $X->transpose->maximum;
    my $range = $max - $min;
    $range->where($range == 0) .= 1.0;
    my $scaled = ($X - $min) / $range;
    return wantarray ? ($scaled, $min, $max) : $scaled;
}

sub l2_normalize {
    my ($X, %opts) = @_;
    my $eps  = $opts{eps} // 1e-12;
    my $norm = sqrt(($X * $X)->sumover);
    $norm->where($norm < $eps) .= 1.0;
    return $X / $norm->dummy(0);
}

sub one_hot_encode {
    my ($labels, $num_classes) = @_;
    $num_classes //= int($labels->max) + 1;
    my $n = $labels->nelem;
    my $out = PDL->zeroes(PDL::float(), $num_classes, $n);
    for my $i (0 .. $n - 1) {
        my $c = int($labels->at($i));
        croak "Class index $c out of range [0, $num_classes)" if $c < 0 || $c >= $num_classes;
        $out->set($c, $i, 1.0);
    }
    return $out;
}

sub t_standardize {
    my ($X, %opts) = @_;
    my $eps = defined($opts{eps}) ? $opts{eps} : 1e-8;
    my ($mean, $denom);
    if (ref($X) && eval { $X->isa('PDL') }) {
        (undef, $mean, $denom) = standard_scale($X, %opts);
    } else {
        my %h = (defined $X ? ($X, %opts) : %opts);
        croak 't_standardize requires a training ndarray or mean => ..., std => ...'
            unless defined $h{mean} && defined $h{std};
        $mean  = PDL->topdl($h{mean});
        $denom = PDL->topdl($h{std})->copy;
        $denom->where($denom <= $eps) .= 1.0;
    }
    return PDL::Transform::t_linear(pre => -$mean, scale => 1.0 / $denom);
}

sub t_minmax {
    my ($X, %opts) = @_;
    my ($min, $max);
    if (ref($X) && eval { $X->isa('PDL') }) {
        (undef, $min, $max) = minmax_scale($X, %opts);
    } else {
        my %h = (defined $X ? ($X, %opts) : %opts);
        croak 't_minmax requires a training ndarray or min => ..., max => ...'
            unless defined $h{min} && defined $h{max};
        $min = PDL->topdl($h{min});
        $max = PDL->topdl($h{max});
    }
    my $range = $max - $min;
    $range->where($range == 0) .= 1.0;
    return PDL::Transform::t_linear(pre => -$min, scale => 1.0 / $range);
}

sub t_l2norm {
    my (%opts) = @_;
    my $eps = defined($opts{eps}) ? $opts{eps} : 1e-12;
    my $me  = PDL::Transform::new('PDL::Transform');
    $me->{name}   = 'L2 normalize';
    $me->{params} = { eps => $eps };
    $me->{func}   = sub {
        my ($in, $opt) = @_;
        return l2_normalize($in, eps => $opt->{eps});
    };
    $me->{inv} = undef;
    return $me;
}

sub t_onehot {
    my ($num_classes) = @_;
    my $me = PDL::Transform::new('PDL::Transform');
    $me->{name}   = 'One-hot encode';
    $me->{params} = { num_classes => $num_classes };
    $me->{func}   = sub {
        my ($in, $opt) = @_;
        return one_hot_encode($in, $opt->{num_classes});
    };
    $me->{inv} = undef;
    return $me;
}

1;

__END__

=head1 NAME

PDL::ML::Preprocess - Machine learning preprocessing utilities for PDL ndarrays

=head1 SYNOPSIS

    use PDL;
    use PDL::ML::Preprocess qw(train_test_split standard_scale minmax_scale l2_normalize one_hot_encode);

    my ($X_tr, $X_te, $y_tr, $y_te) = train_test_split($X, $y, test_size => 0.2, seed => 42);
    my ($X_std, $mean, $std) = standard_scale($X_tr);
    my $oh = one_hot_encode(long([0, 2, 1]), 3);

=head1 DESCRIPTION

C<PDL::ML::Preprocess> provides common tabular and vector preprocessing
functions (train/test splitting, standardization, min-max scaling, L2
normalization, and one-hot encoding) operating directly on L<PDL> ndarrays.

=head1 TUTORIAL

This tutorial demonstrates a leak-free tabular preprocessing pipeline in
Perl/PDL: splitting features and labels, fitting scaling parameters
on the training split only, applying them to the test split, L2-normalizing
embedding vectors, and one-hot encoding integer class labels.

In PDL, tabular matrices use C<(n_features, n_samples)> layout so that the
sample axis is C<dim(-1)>.

    use strict;
    use warnings;
    use PDL;
    use PDL::ML::Preprocess qw(
        train_test_split
        standard_scale
        minmax_scale
        l2_normalize
        one_hot_encode
    );

    # 1. Synthetic dataset: 3 features x 10 samples, 3 classes
    my $X = sequence(double, 3, 10) + 1.0;
    my $y = long([0, 1, 2, 0, 1, 2, 0, 1, 2, 0]);

    # 2. Reproducible 80/20 train/test split
    my ($X_tr, $X_te, $y_tr, $y_te) = train_test_split(
        $X, $y, test_size => 0.2, shuffle => 1, seed => 42,
    );

    # 3. Fit standard scaler on training data, reuse mean/std on test data
    my ($X_tr_std, $mean, $std) = standard_scale($X_tr);
    my $X_te_std = standard_scale($X_te, mean => $mean, std => $std);

    # 4. Fit min-max scaler on training data, reuse min/max on test data
    my ($X_tr_mm, $min, $max) = minmax_scale($X_tr);
    my $X_te_mm = minmax_scale($X_te, min => $min, max => $max);

    # 5. L2-normalize feature vectors (unit norm along dim 0)
    my $X_unit = l2_normalize($X_tr);

    # 6. One-hot encode integer class labels into (num_classes, n_samples)
    my $Y_tr_oh = one_hot_encode($y_tr, 3);

See C<examples/quickstart.pl> in the distribution for a runnable version of this
tutorial.

=head1 FUNCTIONS

Nothing is exported by default. C<$X> has the dimensions (features, samples).

=head2 train_test_split

=for ref

Split samples at random into a training and a test set.

=for usage

    my ($X_train, $X_test) = train_test_split($X);
    my ($X_train, $X_test, $y_train, $y_test) =
        train_test_split($X, $y, test_size => 0.2, seed => 42);

The samples are along the last dimension of C<$X> and C<$y>. C<test_size> is the
fraction for the test set, 0.2 by default, rounded down but at least one sample.
C<< shuffle => 0 >> takes the last samples in place of random ones. With C<seed>
the split is the same every time. The seed is set with C<srand>, so it affects
other users of C<rand> in the program. To give options without C<$y>, pass
C<undef> for it.

=head2 standard_scale

=for ref

Scale each feature to mean 0 and standard deviation 1.

=for usage

    my ($scaled, $mean, $std) = standard_scale($X_train);
    my $test_scaled = standard_scale($X_test, mean => $mean, std => $std);

Returns only the scaled ndarray in scalar context. A standard deviation of at
most C<eps>, 1e-8 by default, is replaced by 1. It is the population standard
deviation, which divides by the number of samples.

=head2 minmax_scale

=for ref

Scale each feature to the range from 0 to 1.

=for usage

    my ($scaled, $min, $max) = minmax_scale($X_train);
    my $test_scaled = minmax_scale($X_test, min => $min, max => $max);

Returns only the scaled ndarray in scalar context. A feature that is always the
same becomes 0.

=head2 l2_normalize

=for ref

Scale each vector to length 1.

=for usage

    my $unit = l2_normalize($X, eps => 1e-12);

The vectors are along the first dimension. One shorter than C<eps>, 1e-12 by
default, is left as it is.

=head2 one_hot_encode

=for ref

Turn class numbers into vectors with a single 1.

=for usage

    my $vectors = one_hot_encode($labels, $num_classes);

The labels are whole numbers from 0. Returns a C<float> ndarray of dimensions
(C<$num_classes>, samples). C<$num_classes> is found from the labels if it is not
given. Dies if a label is out of range.

=head2 t_standardize

=for ref

Make a PDL::Transform that does what standard_scale does.

=for usage

    my $t = t_standardize($X_train);
    my $t = t_standardize(mean => $mean, std => $std);
    my $test_scaled = $t->apply($X_test);

Takes the options of L</standard_scale>. The transform can be inverted.

=head2 t_minmax

=for ref

Make a PDL::Transform that does what minmax_scale does.

=for usage

    my $t = t_minmax($X_train);
    my $t = t_minmax(min => $min, max => $max);
    my $test_scaled = $t->apply($X_test);

The transform can be inverted.

=head2 t_l2norm

=for ref

Make a PDL::Transform that does what l2_normalize does.

=for usage

    my $unit = t_l2norm(eps => 1e-12)->apply($X);

The transform cannot be inverted.

=head2 t_onehot

=for ref

Make a PDL::Transform that does what one_hot_encode does.

=for usage

    my $vectors = t_onehot($num_classes)->apply($labels);

The transform cannot be inverted.

=head1 TYPES

Operates on real numeric PDL ndarrays (promoted to floating-point C<float> or
C<double> for scaling and normalization). Complex ndarrays are not supported
for feature scaling or min-max normalization.

=head1 FUNCTIONS

=head2 train_test_split

=for ref

C<train_test_split> in L<PDL::ML::Preprocess> (Machine learning preprocessing utilities for PDL ndarrays).

=head2 standard_scale

=for ref

C<standard_scale> in L<PDL::ML::Preprocess> (Machine learning preprocessing utilities for PDL ndarrays).

=head2 minmax_scale

=for ref

C<minmax_scale> in L<PDL::ML::Preprocess> (Machine learning preprocessing utilities for PDL ndarrays).

=head2 l2_normalize

=for ref

C<l2_normalize> in L<PDL::ML::Preprocess> (Machine learning preprocessing utilities for PDL ndarrays).

=head2 one_hot_encode

=for ref

C<one_hot_encode> in L<PDL::ML::Preprocess> (Machine learning preprocessing utilities for PDL ndarrays).

=head2 t_standardize

=for ref

C<t_standardize> in L<PDL::ML::Preprocess> (Machine learning preprocessing utilities for PDL ndarrays).

=head2 t_minmax

=for ref

C<t_minmax> in L<PDL::ML::Preprocess> (Machine learning preprocessing utilities for PDL ndarrays).

=head2 t_l2norm

=for ref

C<t_l2norm> in L<PDL::ML::Preprocess> (Machine learning preprocessing utilities for PDL ndarrays).

=head2 t_onehot

=for ref

C<t_onehot> in L<PDL::ML::Preprocess> (Machine learning preprocessing utilities for PDL ndarrays).

=head1 AUTHOR

C.J. Collier E<lt>cjac@google.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 Google LLC

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
