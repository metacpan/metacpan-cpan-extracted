
#!/usr/bin/perl

use strict;
use warnings;

use Test::More;
use FindBin qw($Bin);

use GO::TermFinder::Native;

# Reference probabilities were calculated using exact integer
# binomial coefficients and rational arithmetic.
#
# See tools/generate_probability_references.py.

my $referenceFile =
    "$Bin/data/probability_references.tsv";

open(my $fh, '<', $referenceFile)
    or die "Cannot open $referenceFile: $!\n";

# Skip header.

<$fh>;

my @cases;
my $maxPopulation = 0;

while (my $line = <$fh>) {

    chomp $line;

    next if $line =~ /^\s*$/;

    my @fields = split(/\t/, $line);

    die "Invalid reference data: $line\n"
        unless @fields == 6;

    push @cases, \@fields;

    $maxPopulation = $fields[3]
        if $fields[3] > $maxPopulation;
}

close($fh);

is(scalar(@cases), 20, "All reference cases loaded");

my $d =
    GO::TermFinder::Native::Distributions->new(
        $maxPopulation
    );

isa_ok(
    $d,
    "GO::TermFinder::Native::Distributions"
);

# The historical implementation exhibits increasing
# relative error with population size.
#
# A tolerance of 1e-8 accommodates the observed error
# while allowing for platform-dependent differences
# in floating-point arithmetic.

my $relativeTolerance = 1e-8;

sub checkProbability {

    my ($observed, $reference, $description) = @_;

    # Reject NaN, infinity and out-of-range probabilities,
    # allowing for small positive rounding errors.

    ok(
        defined($observed) &&
        $observed == $observed &&
        $observed >= 0 &&
        $observed <= 1 + $relativeTolerance,
        "$description: valid probability"
    );

    # The C++ API returns double even when Perl uses wider numeric scalars.
    # Round the reference to that same representation before checking underflow.
    my $expected = unpack('d', pack('d', 0 + $reference));

    if ($expected == 0) {

        is(
            $observed,
            0,
            "$description: zero or expected underflow"
        );

        return;
    }

    my $relativeError =
        abs($observed - $expected) / abs($expected);

    ok(
        $relativeError <= $relativeTolerance,
        "$description: numerical accuracy"
    ) or diag(
        sprintf(
            "Expected: %.17e\n" .
            "Observed: %.17e\n" .
            "Relative error: %.6e\n" .
            "Tolerance: %.6e",
            $expected,
            $observed,
            $relativeError,
            $relativeTolerance
        )
    );
}

foreach my $case (@cases) {

    my ($x, $n, $M, $N, $pmf, $tail) = @{$case};

    my $description = "x=$x n=$n M=$M N=$N";

    checkProbability(
        $d->hypergeometric($x, $n, $M, $N),
        $pmf,
        "PMF ($description)"
    );

    checkProbability(
        $d->pValueByHypergeometric($x, $n, $M, $N),
        $tail,
        "Upper tail ($description)"
    );
}

done_testing();
