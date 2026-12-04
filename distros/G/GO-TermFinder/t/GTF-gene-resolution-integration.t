
#!/usr/bin/perl

use strict;
use warnings;

use Test::More;
use File::Temp qw(tempfile);

use GO::AnnotationProvider::AnnotationParser;
use GO::OntologyProvider::OboParser;
use GO::TermFinder;

# Integration regression tests for GTF-013 and GTF-014.
#
# Verify through the public API that:
#
# 1. Standard names take precedence over ambiguous aliases.
# 2. Standard name resolution is case insensitive.
# 3. Ambiguous aliases do not remove valid genes.
# 4. Enrichment results are independent of input order.
# 5. Explicit background populations are resolved correctly.
# 6. Calculated p-values agree with an analytical expectation.

local $GO::TermFinder::WARNINGS = 0;

my $processA = 'GO:9000001';
my $processB = 'GO:9000002';

# Create a minimal ontology with two biological processes.

my ($oboFH, $oboFile) = tempfile(
    SUFFIX => '.obo',
    UNLINK => 1
);

print {$oboFH} <<'OBO';
format-version: 1.2

[Term]
id: GO:0008150
name: biological_process
namespace: biological_process

[Term]
id: GO:9000001
name: process A
namespace: biological_process
is_a: GO:0008150

[Term]
id: GO:9000002
name: process B
namespace: biological_process
is_a: GO:0008150

OBO

close $oboFH or die "Cannot close ontology file: $!";

# Create eight annotated genes.
#
# Two genes are annotated to process A.
# Six genes are annotated to process B.
#
# SHARED is an ambiguous alias for ACT1 and TUB1.
# ACT1 is both a standard name and an alias for CDC8.

my ($gafFH, $gafFile) = tempfile(
    SUFFIX => '.gaf',
    UNLINK => 1
);

my @genes = (
    ['DBID1', 'ACT1',  'SHARED', $processA],
    ['DBID2', 'TUB1',  'SHARED', $processA],
    ['DBID3', 'CDC8',  'ACT1',   $processB],
    ['DBID4', 'GENE4', '',       $processB],
    ['DBID5', 'GENE5', '',       $processB],
    ['DBID6', 'GENE6', '',       $processB],
    ['DBID7', 'GENE7', '',       $processB],
    ['DBID8', 'GENE8', '',       $processB]
);

foreach my $gene (@genes) {

    my ($id, $name, $aliases, $goid) = @{$gene};

    print {$gafFH} join(
        "\t",
        'GOTF',
        $id,
        $name,
        '',
        $goid,
        'PMID:2167309',
        'TAS',
        '',
        'P',
        '',
        $aliases,
        'gene',
        'taxon:4932',
        '20010118',
        'GOTF'
    ), "\n";
}

close $gafFH or die "Cannot close annotation file: $!";

my $annotation =
    GO::AnnotationProvider::AnnotationParser->new(
        annotationFile => $gafFile
    );

my $ontology =
    GO::OntologyProvider::OboParser->new(
        ontologyFile => $oboFile,
        aspect       => 'P'
    );

# Verify the intended properties of the fixture.

is(
    $annotation->numAnnotatedGenes,
    8,
    'Eight genes in annotation file'
);

ok(
    $annotation->nameIsAmbiguous('SHARED'),
    'SHARED is ambiguous'
);

ok(
    !$annotation->nameIsStandardName('SHARED'),
    'SHARED is not a standard name'
);

ok(
    $annotation->nameIsAmbiguous('ACT1'),
    'ACT1 is ambiguous'
);

ok(
    $annotation->nameIsAmbiguous('act1'),
    'Lowercase act1 is ambiguous'
);

ok(
    $annotation->nameIsStandardName('act1'),
    'Lowercase act1 corresponds to a standard name'
);

my $termFinder = GO::TermFinder->new(
    annotationProvider => $annotation,
    ontologyProvider   => $ontology,
    aspect             => 'P'
);

# Analytical expectation:
#
# N = 8 background genes
# K = 2 genes annotated to process A
# n = 2 query genes
# k = 2 observed annotations to process A
#
# P(X >= 2) = C(2,2) * C(6,0) / C(8,2)
#           = 1/28

my $expectedPvalue = 1 / 28;

sub checkEnrichment {

    my ($finder, $description, $input) = @_;

    subtest $description => sub {

        my @query = @{$input};

        is(
            $finder->totalNumGenes,
            8,
            'Correct background population size'
        );

        my @hypotheses = $finder->findTerms(
            genes        => \@query,
            correction   => 'bonferroni',
            calculateFDR => 0
        );

        is_deeply(
            [sort $finder->genesDatabaseIds()],
            [qw(DBID1 DBID2)],
            'Both intended query genes retained'
        );

        is_deeply(
            [$finder->discardedGenes()],
            [],
            'No genes excluded by background filtering'
        );

        # Identify the hypothesis by GO ID rather
        # than relying on its position in the results.

        my @matching = grep {
            $_->{NODE}->goid eq $processA
        } @hypotheses;

        is(
            scalar(@matching),
            1,
            'Exactly one process A hypothesis'
        );

        if (@matching == 1) {

            my $hypothesis = $matching[0];

            is(
                $hypothesis->{NUM_ANNOTATIONS},
                2,
                'Two query genes annotated to process A'
            );

            is(
                $hypothesis->{TOTAL_NUM_ANNOTATIONS},
                2,
                'Two background genes annotated to process A'
            );

            cmp_ok(
                abs($hypothesis->{PVALUE}
                    - $expectedPvalue),
                '<',
                1e-10,
                'P-value agrees with analytical expectation'
            );

            ok(
                defined $hypothesis->{CORRECTED_PVALUE},
                'Bonferroni-corrected p-value defined'
            );

            if (defined $hypothesis->{CORRECTED_PVALUE}) {

                my $corrected =
                    $expectedPvalue * scalar(@hypotheses);

                $corrected = 1 if $corrected > 1;

                cmp_ok(
                    abs($hypothesis->{CORRECTED_PVALUE}
                        - $corrected),
                    '<',
                    1e-10,
                    'Correct Bonferroni-adjusted p-value'
                );
            }

            is_deeply(
                [sort keys %{$hypothesis->{ANNOTATED_GENES}}],
                [qw(DBID1 DBID2)],
                'Correct annotated gene identifiers'
            );
        }

        done_testing();
    };
}

# Reference analysis using database IDs.

checkEnrichment(
    $termFinder,
    'Reference analysis using database IDs',
    [qw(DBID1 DBID2)]
);

# GTF-013: standard name resolution.

foreach my $query (
    [qw(ACT1 TUB1)],
    [qw(act1 TUB1)],
    [qw(Act1 tub1)],
    [qw(aCt1 TuB1)]
) {

    checkEnrichment(
        $termFinder,
        join(', ', @{$query}),
        $query
    );
}

# GTF-014: all six permutations of two valid
# genes and one ambiguous alias.

foreach my $query (
    [qw(SHARED ACT1 TUB1)],
    [qw(ACT1 SHARED TUB1)],
    [qw(ACT1 TUB1 SHARED)],
    [qw(TUB1 SHARED ACT1)],
    [qw(TUB1 ACT1 SHARED)],
    [qw(SHARED TUB1 ACT1)]
) {

    checkEnrichment(
        $termFinder,
        join(', ', @{$query}),
        $query
    );
}

# Combined cases and duplicate identifiers.

foreach my $query (
    [qw(ACT1 SHARED ACT1 TUB1)],
    [qw(ACT1 SHARED SHARED TUB1)],
    [qw(act1 SHARED tub1)],
    [qw(DBID1 ACT1 SHARED DBID2 TUB1)]
) {

    checkEnrichment(
        $termFinder,
        join(', ', @{$query}),
        $query
    );
}

# Explicit background populations.
#
# Adding an ambiguous alias to the background
# must not remove any of the eight valid genes.

my @populations = (
    [qw(DBID1 DBID2 DBID3 DBID4
        DBID5 DBID6 DBID7 DBID8)],

    [qw(SHARED DBID1 DBID2 DBID3 DBID4
        DBID5 DBID6 DBID7 DBID8)],

    [qw(DBID1 SHARED DBID2 DBID3 DBID4
        DBID5 DBID6 DBID7 DBID8)],

    [qw(DBID1 DBID2 DBID3 DBID4
        DBID5 DBID6 DBID7 DBID8 SHARED)],

    [qw(act1 tub1 CDC8 GENE4
        GENE5 GENE6 GENE7 GENE8)]
);

foreach my $population (@populations) {

    my $populationFinder = GO::TermFinder->new(
        annotationProvider => $annotation,
        ontologyProvider   => $ontology,
        aspect             => 'P',
        population         => $population
    );

    checkEnrichment(
        $populationFinder,
        'Explicit population: ' . join(', ', @{$population}),
        [qw(DBID1 DBID2)]
    );
}

done_testing();
