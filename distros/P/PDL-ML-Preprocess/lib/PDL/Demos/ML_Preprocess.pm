package PDL::Demos::ML_Preprocess;

use strict;
use warnings;

sub info { ('ml_preprocess', 'Feature scaling, encoding, and train/test splits for PDL') }

my @demo = (
[comment => q|
Welcome to the PDL::ML::Preprocess demo!

PDL::ML::Preprocess provides feature scaling (standard_scale,
minmax_scale), L2 normalization, one-hot encoding, PDL::Transform
factories, and train/test splitting directly on PDL ndarrays.
|],

[act => q|
use strict;
use warnings;
use PDL;
use PDL::ML::Preprocess qw(standard_scale minmax_scale train_test_split);

# 2 features x 6 samples (dim 0 = features, dim 1 = samples)
my $X = double([
    [10, 100],
    [20, 200],
    [30, 300],
    [40, 400],
    [50, 500],
    [60, 600],
]);
print "Raw features:\n$X\n";

my ($X_scaled, $mean, $std) = standard_scale($X);
print "StandardScaled (zero mean, unit variance):\n$X_scaled\n";
|],

[act => q|
# minmax_scale maps each feature into [0, 1]:
my ($X_mm, $min, $max) = minmax_scale($X);
print "MinMaxScaled [0, 1]:\n$X_mm\n";

# Deterministic train/test split:
my $y = double(0, 0, 0, 1, 1, 1);
my ($X_tr, $X_te, $y_tr, $y_te) = train_test_split(
    $X, $y, test_size => 0.33, seed => 42
);
print "Train shape: [", join(',', $X_tr->dims), "], Test shape: [", join(',', $X_te->dims), "]\n";
|],

[comment => q|
That's PDL::ML::Preprocess! See `perldoc PDL::ML::Preprocess` for
l2_normalize, one_hot_encode, and t_standardize/t_minmax transforms.
|],
);

sub demo { @demo }

1;

=pod

=head1 FUNCTIONS

=head2 info

=for ref

C<info> in L<PDL::Demos::ML_Preprocess> (PDL::Demos::ML_Preprocess public interface).

=head2 demo

=for ref

C<demo> in L<PDL::Demos::ML_Preprocess> (PDL::Demos::ML_Preprocess public interface).

=cut
