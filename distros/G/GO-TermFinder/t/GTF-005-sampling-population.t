
#!/usr/bin/perl

use strict;
use warnings;

use Test::More tests => 30;
use File::Temp qw(tempfile);

use GO::TermFinder;
use GO::AnnotationProvider::AnnotationParser;
use GO::OntologyProvider::OboParser;

# Regression test for GTF-005:
# The simulation sampling population must contain the
# same resolved, deduplicated database IDs as the
# background population used for annotation counts.

$GO::TermFinder::WARNINGS = 0;

my $fakePrefix = 'NO_DETERMINED_DATABASE_ID_';

# Construct a minimal biological process ontology.

my ($oboFh, $oboFile) = tempfile(
    SUFFIX => '.obo',
    UNLINK => 1
);

print {$oboFh} <<'OBO';
format-version: 1.2

[Term]
id: GO:0008150
name: biological_process
namespace: biological_process

[Term]
id: GO:9000001
name: synthetic process one
namespace: biological_process
is_a: GO:0008150

[Term]
id: GO:9000002
name: synthetic process two
namespace: biological_process
is_a: GO:0008150

OBO

close $oboFh or die "Cannot close $oboFile: $!";

# Construct a minimal annotation file.

my ($gafFh, $gafFile) = tempfile(
    SUFFIX => '.gaf',
    UNLINK => 1
);

my @genes = (
    ['DBID1', 'GENE1', 'ALIAS1A|ALIAS1B', 'GO:9000001'],
    ['DBID2', 'GENE2', 'ALIAS2A|ALIAS2B', 'GO:9000001'],
    ['DBID3', 'GENE3', 'ALIAS3A|ALIAS3B', 'GO:9000002'],
    ['DBID4', 'GENE4', 'ALIAS4A|ALIAS4B', 'GO:9000002'],
);

foreach my $gene (@genes) {

    my ($id, $name, $aliases, $goid) = @{$gene};

    print {$gafFh} join(
        "\t",
        'GOTF',
        $id,
        $name,
        '',
        $goid,
        'PMID:1',
        'IDA',
        '',
        'P',
        '',
        $aliases,
        'gene',
        'taxon:4932',
        '20090101',
        'GOTF'
    ), "\n";
}

close $gafFh or die "Cannot close $gafFile: $!";

my $ontology = GO::OntologyProvider::OboParser->new(
    ontologyFile => $oboFile,
    aspect       => 'P'
);

my $annotation = GO::AnnotationProvider::AnnotationParser->new(
    annotationFile => $gafFile
);

# Test the background size, sampling array and sampling
# without replacement for each population configuration.

sub checkPopulation {

    my ($description, $args, $expected) = @_;

    my $termFinder = GO::TermFinder->new(
        annotationProvider => $annotation,
        ontologyProvider   => $ontology,
        aspect             => 'P',
        %{$args}
    );

    my $expectedSize = scalar @{$expected};

    is(
        $termFinder->totalNumGenes,
        $expectedSize,
        "$description: background population size"
    );

    my @samplingPopulation =
        $termFinder->__samplingPopulation;

    is_deeply(
        [sort @samplingPopulation],
        [sort @{$expected}],
        "$description: sampling population membership"
    );

    # Sample the entire background without replacement.
    # Sorting makes the comparison independent of the
    # random order in which genes are selected.

    my $sample = $termFinder->__listOfRandomGenes(
        \@samplingPopulation,
        $termFinder->totalNumGenes,
        $termFinder->totalNumGenes
    );

    is_deeply(
        [sort @{$sample}],
        [sort @{$expected}],
        "$description: complete sample membership"
    );
}

# Case 1: No explicitly defined population.

checkPopulation(
    'Default population',
    {},
    [qw(DBID1 DBID2 DBID3 DBID4)]
);

# Case 2: Restricted population of database IDs.

checkPopulation(
    'Unique database IDs',
    { population => [qw(DBID1 DBID3)] },
    [qw(DBID1 DBID3)]
);

# Case 3: Standard gene names.

checkPopulation(
    'Standard gene names',
    { population => [qw(GENE1 GENE3)] },
    [qw(DBID1 DBID3)]
);

# Case 4: Gene aliases.

checkPopulation(
    'Gene aliases',
    { population => [qw(ALIAS1A ALIAS3B)] },
    [qw(DBID1 DBID3)]
);

# Case 5: Repeated database IDs.

checkPopulation(
    'Repeated database IDs',
    { population => [qw(DBID1 DBID1 DBID3)] },
    [qw(DBID1 DBID3)]
);

# Case 6: Different identifiers for the same gene.

checkPopulation(
    'Mixed redundant identifiers',
    {
        population => [
            qw(DBID1 GENE1 ALIAS1A ALIAS1B
               DBID2 GENE2 ALIAS2A DBID3)
        ]
    },
    [qw(DBID1 DBID2 DBID3)]
);

# Case 7: Whitespace and empty identifiers.

checkPopulation(
    'Whitespace and empty identifiers',
    {
        population => [
            ' DBID1 ',
            '',
            '   ',
            'GENE1',
            ' DBID3 '
        ]
    },
    [qw(DBID1 DBID3)]
);

# Case 8: Explicitly named unannotated genes.

checkPopulation(
    'Named unannotated genes',
    { population => [qw(DBID1 UNKNOWN1 UNKNOWN2)] },
    [
        'DBID1',
        $fakePrefix . 'UNKNOWN1',
        $fakePrefix . 'UNKNOWN2'
    ]
);

# Case 9: Repeated unannotated genes.

checkPopulation(
    'Repeated unannotated genes',
    {
        population => [
            qw(DBID1 UNKNOWN1 UNKNOWN1 UNKNOWN2)
        ]
    },
    [
        'DBID1',
        $fakePrefix . 'UNKNOWN1',
        $fakePrefix . 'UNKNOWN2'
    ]
);

# Case 10: Larger implicit background population.
# Additional unannotated genes must still be included.

checkPopulation(
    'Additional unnamed unannotated genes',
    { totalNumGenes => 6 },
    [
        qw(DBID1 DBID2 DBID3 DBID4),
        $fakePrefix . '4',
        $fakePrefix . '5'
    ]
);
