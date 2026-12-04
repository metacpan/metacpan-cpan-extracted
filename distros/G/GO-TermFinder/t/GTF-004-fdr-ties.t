
#!/usr/bin/perl

use strict;
use warnings;

use Test::More;
use GO::TermFinder;

# Regression test for GTF-004:
# All hypotheses with the same p-value must have the
# same FDR and expected number of false positives.

# We exercise the actual __calculateFDR method, but
# substitute deterministic simulation results.
#
# This isolates the FDR calculation from random
# sampling, annotation resolution and ontology traversal.

my $pvaluesKey = 'GO::TermFinder::__pValues';

sub checkFDR {

    my ($description, $real, $simulated, $expected) = @_;

    subtest $description => sub {

        # Construct a minimal TermFinder object containing
        # the observed hypotheses.

        my $termFinder = bless {
            $pvaluesKey => [
                map { { PVALUE => $_ } } @{$real}
            ]
        }, 'GO::TermFinder';

        my $simulationCount = 0;

        {
            no warnings 'redefine';

            # Isolate the calculation from unrelated
            # TermFinder object state.

            local *GO::TermFinder::__saveVariables =
                sub { return {} };

            local *GO::TermFinder::__restoreVariables =
                sub { return };

            local *GO::TermFinder::__samplingPopulation =
                sub { return qw(DBID1 DBID2 DBID3) };

            local *GO::TermFinder::genesDatabaseIds =
                sub { return ('DBID1', 'DBID2') };

            # Supply predetermined p-values for each
            # simulation. Return fresh hash references.

            local *GO::TermFinder::__runOneSimulation =
                sub {

                    my $index =
                        $simulationCount % scalar(@{$simulated});

                    $simulationCount++;

                    return map {
                        { PVALUE => $_ }
                    } @{$simulated->[$index]};
                };

            $termFinder->__calculateFDR;
        }

        is(
            $simulationCount,
            50,
            'Exactly 50 simulations performed'
        );

        my $results = $termFinder->{$pvaluesKey};

        is(
            scalar(@{$results}),
            scalar(@{$real}),
            'Number of observed hypotheses preserved'
        );

        foreach my $i (0 .. $#{$real}) {

            my $hypothesis = $results->[$i];

            my ($observations, $fdr, $falsePositives) =
                @{$expected->[$i]};

            my $label = 'Hypothesis ' . ($i + 1);

            is(
                $hypothesis->{PVALUE},
                $real->[$i],
                "$label: original p-value preserved"
            );

            cmp_ok(
                abs($hypothesis->{FDR_OBSERVATIONS}
                    - $observations),
                '<',
                1e-10,
                "$label: mean simulated discoveries"
            );

            cmp_ok(
                abs($hypothesis->{FDR_RATE} - $fdr),
                '<',
                1e-10,
                "$label: FDR"
            );

            cmp_ok(
                abs($hypothesis->{EXPECTED_FALSE_POSITIVES}
                    - $falsePositives),
                '<',
                1e-10,
                "$label: expected false positives"
            );
        }

        done_testing();
    };
}

# Expected values for each observed hypothesis:
#
# [mean simulated discoveries, FDR, expected false positives]

# Case 1: No ties.
# This behavior should be unchanged by the patch.

checkFDR(
    'Distinct p-values',
    [0.01, 0.02, 0.05, 0.10],
    [
        [0.015, 0.04, 0.08]
    ],
    [
        [0, 0,   0],
        [1, 1/2, 1],
        [2, 2/3, 2],
        [3, 3/4, 3]
    ]
);

# Case 2: Three hypotheses tied at the beginning.

checkFDR(
    'Tie at beginning',
    [0.01, 0.01, 0.01, 0.05],
    [
        [0.005, 0.03]
    ],
    [
        [1, 1/3, 1],
        [1, 1/3, 1],
        [1, 1/3, 1],
        [2, 1/2, 2]
    ]
);

# Case 3: Tie in the middle.

checkFDR(
    'Tie in middle',
    [0.01, 0.02, 0.02, 0.05],
    [
        [0.005, 0.015, 0.04]
    ],
    [
        [1, 1,   1],
        [2, 2/3, 2],
        [2, 2/3, 2],
        [3, 3/4, 3]
    ]
);

# Case 4: Multiple groups of tied p-values.
# Also test that equality with a simulated p-value
# counts as a discovery.

checkFDR(
    'Multiple tie groups',
    [0.01, 0.01, 0.02, 0.02, 0.05],
    [
        [0.01, 0.02, 0.04]
    ],
    [
        [1, 1/2, 1],
        [1, 1/2, 1],
        [2, 1/2, 2],
        [2, 1/2, 2],
        [3, 3/5, 3]
    ]
);

# Case 5: All observed hypotheses are tied.
#
# Alternate between simulations containing one
# discovery and simulations containing none.
# The mean number of discoveries is therefore 0.5.

checkFDR(
    'All hypotheses tied',
    [0.01, 0.01, 0.01, 0.01],
    [
        [0.005],
        []
    ],
    [
        [0.5, 1/8, 0.5],
        [0.5, 1/8, 0.5],
        [0.5, 1/8, 0.5],
        [0.5, 1/8, 0.5]
    ]
);

# Case 6: FDR must be capped at 1.
#
# Five simulated discoveries, but only three
# observed discoveries at this threshold.
#
# The expected number of false positives should
# therefore be capped at three for every hypothesis.

checkFDR(
    'Capped FDR with tied hypotheses',
    [0.01, 0.01, 0.01],
    [
        [0.001, 0.002, 0.003, 0.004, 0.005]
    ],
    [
        [5, 1, 3],
        [5, 1, 3],
        [5, 1, 3]
    ]
);

# Case 7: No simulated hypotheses meet any
# of the observed p-value thresholds.

checkFDR(
    'Zero FDR with tied hypotheses',
    [0.01, 0.01, 0.02],
    [
        [0.05, 0.10]
    ],
    [
        [0, 0, 0],
        [0, 0, 0],
        [0, 0, 0]
    ]
);

my @observed = (0, 0, 0.02, 0.02, 0.08, 0.11, 0.3, 0.5, 1, 1);
my @draws = (
    [0, 0, 0.02, 0.3, 1],
    [],
    [0.01, 0.02, 0.02, 0.11, 0.11, 0.5, 1],
    [0, 0.01, 0.02, 0.05, 0.07, 0.08, 0.10, 0.11, 0.2, 0.3, 0.5, 1, 1],
    [0.5, 0.5],
);
my @reference;
for my $cutoff (@observed) {
    my $discoveries = grep { $_ <= $cutoff } @observed;
    my $simulated_discoveries = 0;
    for my $simulation (0..49) {
        $simulated_discoveries += grep { $_ <= $cutoff } @{$draws[$simulation % @draws]};
    }
    my $mean = $simulated_discoveries / 50;
    my $rate = $mean / $discoveries;
    $rate = 1 if $rate > 1;
    push @reference, [$mean, $rate, $rate * $discoveries];
}
checkFDR('Sorted sweep agrees with independent counts at every cutoff', \@observed, \@draws, \@reference);

done_testing();
