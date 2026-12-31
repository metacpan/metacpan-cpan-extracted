package PDL::ML::Engine::MLPack;

use strict;
use warnings;
use Carp qw(croak);
use Exporter 'import';
use XSLoader;

use PDL::Core;
use PDL::Types;
use PDL::Slices;

our $VERSION = '0.019';

our @EXPORT_OK = qw(
    mlpack_version
    linear_regression
    kmeans
);

XSLoader::load('PDL::ML::Engine::MLPack', $VERSION);

sub engine_name     { return 'mlpack'; }
sub backend_version { return mlpack_version(); }
sub CLONE_SKIP      { 1 }

sub new {
    my ($class, %opts) = @_;
    my $algo = $opts{algorithm} // 'linear_regression';
    croak "Unsupported MLPack estimator algorithm '$algo' (supported: linear_regression)"
        unless $algo eq 'linear_regression';
    my $lambda = exists $opts{lambda} ? $opts{lambda} + 0.0 : 0.0;
    my $ptr = _xs_lr_new($lambda);
    return bless {
        _ptr      => $ptr,
        algorithm => $algo,
        lambda    => $lambda,
    }, $class;
}

sub fit {
    my ($self, $x, $y) = @_;
    croak 'fit($X, $y) requires feature matrix $X and target vector $y'
        unless defined $x && defined $y;
    _xs_lr_fit($self->{_ptr}, $x->double(), $y->double());
    return $self;
}

sub predict {
    my ($self, $x) = @_;
    croak 'predict($X) requires a feature matrix $X' unless defined $x;
    return _xs_lr_predict($self->{_ptr}, $x->double());
}

sub save {
    my ($self, $path) = @_;
    croak 'save($path) requires a file path' unless defined $path && length $path;
    return _xs_lr_save($self->{_ptr}, $path);
}

sub load {
    my ($class, $path) = @_;
    croak 'load($path) requires a file path' unless defined $path && length $path;
    my $ptr = _xs_lr_load($path);
    return bless {
        _ptr      => $ptr,
        algorithm => 'linear_regression',
    }, $class;
}

sub DESTROY {
    my ($self) = @_;
    _xs_lr_free($self->{_ptr}) if $self->{_ptr};
    $self->{_ptr} = 0;
}

sub linear_regression {
    my ($x, $y, %opts) = @_;
    my $lambda = exists $opts{lambda} ? $opts{lambda} : 0.0;
    return _xs_linear_regression($x->double(), $y->double(), $lambda);
}

sub kmeans {
    my ($x, $k) = @_;
    $k ||= 2;
    return _xs_kmeans($x->double(), $k);
}

1;

__END__

=encoding UTF-8

=head1 NAME

PDL::ML::Engine::MLPack - mlpack C++17 classical machine learning bindings for PDL

=head1 SYNOPSIS

    use PDL;
    use PDL::ML::Engine::MLPack qw(mlpack_version linear_regression kmeans);

    my $X = double([[1, 2], [2, 3], [3, 4], [4, 5]]);
    my $y = double([3, 5, 7, 9]);

    my ($params, $preds) = linear_regression($X, $y, lambda => 0.0);
    my ($assignments, $centroids) = kmeans($X, 2);

=head1 DESCRIPTION

C<PDL::ML::Engine::MLPack> binds L<PDL> ndarrays directly to C<mlpack> (C++17 classical
machine learning library backed by Armadillo) via C99 XS and a C++17 bridge.

=head1 FUNCTIONS

Nothing is exported by default. Feature matrices have the dimensions (features,
samples), so each row of a printed matrix is one sample. All inputs are converted
to C<double>.

=head2 mlpack_version

=for ref

Return the linked C<mlpack> version string.

=for usage

    $ver = mlpack_version();

=head2 linear_regression

=for ref

Fit a linear regression, and predict the samples that it was fitted to.

=for usage

    ($params, $preds) = linear_regression($X, $y, lambda => 0.0);

C<$y> has one value for each sample. C<lambda> is the strength of the ridge (L2)
penalty. It is 0 by default, which gives ordinary least squares.

Returns two C<double> ndarrays: the intercept followed by one coefficient for
each feature, and one prediction for each sample. Dies if the dimensions do not
match. To predict other samples, use L</new> and L</fit>.

=head2 kmeans

=for ref

Divide samples into clusters with the k-means algorithm.

=for usage

    ($assignments, $centroids) = kmeans($X, $k);

C<$k> is the number of clusters, 2 by default. Returns the cluster of each sample,
counted from 0, as a C<longlong> ndarray, and the centres of the clusters as a
C<double> ndarray of dimensions (features, clusters). Dies if there are fewer
samples than clusters.

=head1 METHODS

These are for an object that keeps a fitted model. Linear regression is the only
algorithm that has one.

=head2 new

=for ref

Create a linear regression model that is not fitted yet.

=for usage

    my $model = PDL::ML::Engine::MLPack->new(lambda => 0.1);

C<lambda> is as for L</linear_regression>. C<algorithm> may be given, but dies for
anything except C<linear_regression>.

=head2 fit

=for ref

Fit the model to samples.

=for usage

    $model->fit($X, $y);

C<$X> has the dimensions (features, samples), and C<$y> has one value for each
sample. Replaces an earlier fit. Returns the object. Dies if the dimensions do
not match.

=head2 predict

=for ref

Predict the values of samples with a fitted model.

=for usage

    my $predictions = $model->predict($X);

Returns a C<double> ndarray with one value for each sample. Dies if the model is
not fitted, or was fitted to a different number of features.

=head2 save

=for ref

Write a fitted model to a file.

=for usage

    $model->save($path);

Returns 1. Dies if the model is not fitted or the file cannot be opened. The
format is binary, and differs between mlpack 4 and earlier versions.

=head2 load

=for ref

Read a model that L</save> wrote.

=for usage

    my $model = PDL::ML::Engine::MLPack->load($path);

Returns a fitted object. Dies if the file cannot be read.

=head2 engine_name

=for ref

Return the name of this engine, C<mlpack>.

=for usage

    my $name = PDL::ML::Engine::MLPack->engine_name;

=head2 backend_version

=for ref

Return the version of mlpack, as L</mlpack_version> does.

=for usage

    my $version = PDL::ML::Engine::MLPack->backend_version;

=head1 TUTORIAL

This tutorial adapts the classic C<mlpack> linear regression and K-Means
clustering quickstarts to Perl and L<PDL>.

=head2 1. Ordinary Least Squares and Ridge Regression

Build a 2D feature matrix C<$X> (rows = samples, columns = features) and a 1D
target vector C<$y> as L<PDL> ndarrays, then fit a linear model with
C<linear_regression>:

    use strict;
    use warnings;
    use PDL;
    use PDL::ML::Engine::MLPack qw(mlpack_version linear_regression kmeans);

    print 'mlpack version: ', mlpack_version(), "\n";

    # True relation: y = 1 + 2*x1 + 3*x2
    my $X = double([
        [1, 0],
        [0, 1],
        [1, 1],
        [2, 1],
        [1, 2],
        [2, 2],
    ]);
    my $y = double([3, 4, 6, 8, 9, 11]);

    # OLS (lambda => 0.0)
    my ($params, $preds) = linear_regression($X, $y, lambda => 0.0);
    my $max_err = abs($preds - $y)->max();
    print 'OLS parameters: ', $params, "\n";
    print 'OLS max error:  ', $max_err, "\n";

    # L2-regularized Ridge regression (lambda > 0)
    my ($ridge_params, $ridge_preds) = linear_regression($X, $y, lambda => 0.1);
    print 'Ridge parameters: ', $ridge_params, "\n";

=head2 2. K-Means Clustering

Pass a 2D matrix of observations and the desired cluster count C<$k> to
C<kmeans> to obtain per-point cluster assignments and learned centroids:

    my $pts = double([
        [ 0.0,  0.0],
        [ 0.1,  0.1],
        [ 0.0,  0.2],
        [10.0, 10.0],
        [10.1, 10.1],
        [10.0, 10.2],
    ]);

    my ($assignments, $centroids) = kmeans($pts, 2);
    print 'Cluster assignments: ', $assignments, "\n";
    print 'Centroids: ', $centroids, "\n";

See F<examples/quickstart.pl> in the distribution for a complete runnable
script.

=head1 TYPES

Supports standard real numeric PDL types (C<byte>, C<short>, C<long>, C<longlong>, C<float>, C<double> as supported by the underlying library). Complex types (C<cfloat>, C<cdouble>) are not supported by this backend.


=head1 STABILITY NOTICE

This distribution is a Wave 2+ Layer 3b engine outside the Wave 1
L<PDL::ML> ndarray-runner contract. Its API is anticipated to evolve in
a future release to unify with L<PDL::ML>.

=head1 SEE ALSO

L<PDL>, L<PDL::XGBoost>, L<PDL::Torch>, L<PDL::FAISS>, L<PDL::DuckDB>

=head1 AUTHOR

C.J. Collier <cjac@google.com>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 Google LLC

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
