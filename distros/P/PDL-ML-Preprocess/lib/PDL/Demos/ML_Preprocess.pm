package PDL::Demos::ML_Preprocess;

use strict;
use warnings;

sub info { ('ml_preprocess', 'Feature scaling, encoding, and train/test splits for PDL') }

my @demo = (
[comment => q|
Welcome to the PDL::ML::Preprocess demo!

PDL::ML::Preprocess provides scikit-learn-style feature scaling
(StandardScaler, MinMaxScaler), one-hot encoding, and train/test
splitting directly on PDL ndarrays.
|],

[act => q|
use PDL;
use PDL::ML::Preprocess;

# 6 samples x 2 features (columns = features, rows = samples)
my $X = double([
    [10, 100],
    [20, 200],
    [30, 300],
    [40, 400],
    [50, 500],
    [60, 600],
]);
print "Raw features:\n$X\n";

my $scaler = PDL::ML::Preprocess::StandardScaler->new;
my $X_scaled = $scaler->fit_transform($X);
print "StandardScaled (zero mean, unit variance):\n$X_scaled\n";
|],

[act => q|
# MinMaxScaler maps each feature into [0, 1]:
my $mm = PDL::ML::Preprocess::MinMaxScaler->new;
my $X_mm = $mm->fit_transform($X);
print "MinMaxScaled [0, 1]:\n$X_mm\n";

# Deterministic train/test split:
my $y = double(0, 0, 0, 1, 1, 1);
my ($X_tr, $X_te, $y_tr, $y_te) = PDL::ML::Preprocess::train_test_split(
    $X, $y, test_size => 0.33, seed => 42
);
print "Train shape: [", join(',', $X_tr->dims), "], Test shape: [", join(',', $X_te->dims), "]\n";
|],

[comment => q|
That's PDL::ML::Preprocess! See `perldoc PDL::ML::Preprocess` for
OneHotEncoder, Imputer, and Pipeline composition.
|],
);

sub demo { @demo }

1;
