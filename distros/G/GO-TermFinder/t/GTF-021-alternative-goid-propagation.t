#!/usr/bin/perl

use strict;
use warnings;

use Test::More;
use File::Temp qw(tempfile);

use GO::AnnotationProvider::AnnotationParser;
use GO::OntologyProvider::OboParser;
use GO::TermFinder;

# GTF-021: Alternative GO identifiers must be canonicalized
# during annotation propagation.
#
# Also verify that obsolete and unrecognized annotations
# are silently ignored without removing genes from the
# background population.

local $GO::TermFinder::WARNINGS = 1;

my $root      = 'GO:0008150';
my $primary   = 'GO:9000001';
my $alternate = 'GO:9000002';
my $child     = 'GO:9000003';
my $obsolete  = 'GO:9000004';
my $missing   = 'GO:9000005';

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
alt_id: GO:9000002
is_a: GO:0008150

[Term]
id: GO:9000003
name: child of process A
namespace: biological_process
is_a: GO:9000001

[Term]
id: GO:9000004
name: obsolete process
namespace: biological_process
is_obsolete: true
replaced_by: GO:9000001

OBO

close $oboFH or die "Cannot close ontology file: $!";

my ($gafFH, $gafFile) = tempfile(
    SUFFIX => '.gaf',
    UNLINK => 1
);

my @annotations = (
    ['DBID1', $primary],
    ['DBID2', $alternate],
    ['DBID3', $primary],
    ['DBID3', $alternate],
    ['DBID4', $child],
    ['DBID5', $primary],
    ['DBID5', $obsolete],
    ['DBID6', $obsolete],
    ['DBID7', $missing],
    ['DBID8', $root]
);

foreach my $entry (@annotations) {

    my ($id, $goid) = @{$entry};

    print {$gafFH} join(
        "\t",
        'GOTF',
        $id,
        $id,
        '',
        $goid,
        'PMID:2167309',
        'TAS',
        '',
        'P',
        '',
        '',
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

is(
    $ontology->nodeFromId($alternate)->goid,
    $primary,
    'Alternative identifier resolves to primary identifier'
);

ok(
    !$ontology->nodeFromId($obsolete),
    'Obsolete identifier absent from active ontology'
);

ok(
    !$ontology->nodeFromId($missing),
    'Unrecognized identifier absent from ontology'
);

# Capture diagnostics during background initialization.

my $termFinder;
my $diagnostics = '';

{
    local *STDERR;

    open STDERR, '>', \$diagnostics
        or die "Cannot capture STDERR: $!";

    $termFinder = GO::TermFinder->new(
        annotationProvider => $annotation,
        ontologyProvider   => $ontology,
        aspect             => 'P'
    );
}

is(
    $diagnostics,
    '',
    'Unresolved annotations do not generate warnings'
);

is(
    $termFinder->totalNumGenes,
    8,
    'All eight genes retained in background population'
);

# Check background annotation counts.

my @expectedCounts = (
    [$primary,     5, 'Primary term'],
    [$alternate,   0, 'Alternative identifier'],
    [$child,       1, 'Child term'],
    [$root,        1, 'Direct aspect root'],
    [$obsolete,    0, 'Obsolete identifier'],
    [$missing,     0, 'Unrecognized identifier'],
    ['GO:0003673', 8, 'Synthetic ontology root'],
    ['GO:XXXXXXX', 2, 'Unannotated node']
);

foreach my $entry (@expectedCounts) {

    my ($goid, $expected, $description) = @{$entry};

    my $observed =
        $termFinder->__totalNumAnnotationsToGoId($goid);

    $observed = 0 unless defined $observed;

    is(
        $observed,
        $expected,
        "$description has correct background count"
    );

}

# Check propagated annotations for individual genes.

my %expectedGeneAnnotations = (
    DBID1 => [$primary],
    DBID2 => [$primary],
    DBID3 => [$primary],
    DBID4 => [$primary, $child],
    DBID5 => [$primary],
    DBID6 => ['GO:XXXXXXX'],
    DBID7 => ['GO:XXXXXXX'],
    DBID8 => []
);

foreach my $gene (sort keys %expectedGeneAnnotations) {

    my @observed = grep {
        $_ ne $root && $_ ne 'GO:0003673'
    } @{
        $termFinder->__allGOIDsForDatabaseId($gene)
    };

    is_deeply(
        [sort @observed],
        [sort @{$expectedGeneAnnotations{$gene}}],
        "$gene has correct propagated annotations"
    );

}

# Public API integration test.
#
# All five query genes are annotated to process A,
# either directly or indirectly.
#
# N = 8
# K = 5
# n = 5
# k = 5
#
# P(X >= 5) = C(5,5) * C(3,0) / C(8,5)
#           = 1/56

my @query = qw(DBID1 DBID2 DBID3 DBID4 DBID5);

my @hypotheses = $termFinder->findTerms(
    genes        => \@query,
    correction   => 'bonferroni',
    calculateFDR => 0
);

is_deeply(
    [sort $termFinder->genesDatabaseIds()],
    [sort @query],
    'All five query genes retained'
);

my @matching = grep {
    $_->{NODE}->goid eq $primary
} @hypotheses;

is(
    scalar(@matching),
    1,
    'Exactly one hypothesis for primary term'
);

if (@matching == 1) {

    my $hypothesis = $matching[0];

    is(
        $hypothesis->{NUM_ANNOTATIONS},
        5,
        'Five query genes annotated to primary term'
    );

    is(
        $hypothesis->{TOTAL_NUM_ANNOTATIONS},
        5,
        'Five background genes annotated to primary term'
    );

    cmp_ok(
        abs($hypothesis->{PVALUE} - 1/56),
        '<',
        1e-10,
        'P-value agrees with analytical expectation'
    );

    is_deeply(
        [sort keys %{$hypothesis->{ANNOTATED_GENES}}],
        [sort @query],
        'All five genes associated with primary hypothesis'
    );

}

# Genes with only obsolete or unrecognized annotations
# should be eligible for enrichment of the unannotated node.
#
# N = 8, K = 2, n = 2, k = 2
# P(X >= 2) = 1/28

my @unknownQuery = qw(DBID6 DBID7);

my @unknownHypotheses = $termFinder->findTerms(
    genes        => \@unknownQuery,
    correction   => 'bonferroni',
    calculateFDR => 0
);

my @unknownMatching = grep {
    $_->{NODE}->goid eq 'GO:XXXXXXX'
} @unknownHypotheses;

is(
    scalar(@unknownMatching),
    1,
    'Exactly one unannotated hypothesis'
);

if (@unknownMatching == 1) {

    my $hypothesis = $unknownMatching[0];

    is(
        $hypothesis->{NUM_ANNOTATIONS},
        2,
        'Two unannotated query genes'
    );

    is(
        $hypothesis->{TOTAL_NUM_ANNOTATIONS},
        2,
        'Two unannotated background genes'
    );

    cmp_ok(
        abs($hypothesis->{PVALUE} - 1/28),
        '<',
        1e-10,
        'Unannotated enrichment has correct p-value'
    );

}

done_testing();
