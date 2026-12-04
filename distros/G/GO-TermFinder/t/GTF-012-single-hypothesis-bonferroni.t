
#!/usr/bin/perl

use strict;
use warnings;

use Test::More;
use GO::TermFinder;

# Regression test for GTF-012:
# Bonferroni correction must populate CORRECTED_PVALUE
# even when only one hypothesis has been tested.
#
# This bug was identified and fixed in the author's
# unpublished CVS working directory in March 2010.

my $pvaluesKey = 'GO::TermFinder::__pValues';

sub checkBonferroni {

    my ($description, $raw, $expected) = @_;

    subtest $description => sub {

        my $termFinder = bless {
            $pvaluesKey => [
                map { { PVALUE => $_ } } @{$raw}
            ]
        }, 'GO::TermFinder';

        $termFinder->__correctPvaluesBybonferroni;

        my @results = $termFinder->__pValues;

        is(
            scalar(@results),
            scalar(@{$raw}),
            'Number of hypotheses preserved'
        );

        foreach my $i (0 .. $#{$raw}) {

            my $hypothesis = $results[$i];
            my $label = 'Hypothesis ' . ($i + 1);

            is(
                $hypothesis->{PVALUE},
                $raw->[$i],
                "$label: raw p-value unchanged"
            );

            ok(
                exists $hypothesis->{CORRECTED_PVALUE},
                "$label: corrected p-value exists"
            );

            if (defined $hypothesis->{CORRECTED_PVALUE}) {

                cmp_ok(
                    abs($hypothesis->{CORRECTED_PVALUE}
                        - $expected->[$i]),
                    '<',
                    1e-12,
                    "$label: corrected p-value is correct"
                );

            } else {

                fail("$label: corrected p-value is undefined");
            }
        }

        done_testing();
    };
}

checkBonferroni(
    'No hypotheses',
    [],
    []
);

checkBonferroni(
    'Single hypothesis',
    [0.03],
    [0.03]
);

checkBonferroni(
    'Single hypothesis with p-value zero',
    [0],
    [0]
);

checkBonferroni(
    'Single hypothesis with p-value one',
    [1],
    [1]
);

checkBonferroni(
    'Two hypotheses',
    [0.01, 0.20],
    [0.02, 0.40]
);

checkBonferroni(
    'Three hypotheses with capping',
    [0.01, 0.20, 0.50],
    [0.03, 0.60, 1]
);

checkBonferroni(
    'Multiple identical p-values',
    [0.02, 0.02, 0.02],
    [0.06, 0.06, 0.06]
);

checkBonferroni(
    'Boundary conditions',
    [0, 0.25, 0.50, 1],
    [0, 1, 1, 1]
);

done_testing();
