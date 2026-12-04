
#!/usr/bin/perl

use strict;
use warnings;

use Test::More;
use File::Temp qw(tempfile);

use GO::AnnotationProvider::AnnotationParser;
use GO::OntologyProvider::OboParser;
use GO::TermFinder;

# Regression test for GTF-014:
# An ambiguous alias must not cause a previously
# resolved gene to be removed from the gene list.
#
# Gene resolution must be invariant to input order.

local $GO::TermFinder::WARNINGS = 0;

# Create a minimal ontology.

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
name: test process
namespace: biological_process
is_a: GO:0008150

OBO

close $oboFH or die "Cannot close ontology file: $!";

# Create an annotation file in which SHARED
# is an ambiguous alias for two different genes.

my ($gafFH, $gafFile) = tempfile(
    SUFFIX => '.gaf',
    UNLINK => 1
);

my @genes = (
    ['DBID1', 'ACT1', 'ACTIN|SHARED|CDC8'],
    ['DBID2', 'TUB1', 'TUBULIN|SHARED'],
    ['DBID3', 'CDC8', 'ALIAS3']
);

foreach my $gene (@genes) {

    my ($id, $name, $aliases) = @{$gene};

    print {$gafFH} join(
        "\t",
        'GOTF',
        $id,
        $name,
        '',
        'GO:9000001',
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

my $termFinder = GO::TermFinder->new(
    annotationProvider => $annotation,
    ontologyProvider   => $ontology,
    aspect             => 'P'
);

# Verify the properties of the synthetic fixture.

ok(
    $annotation->nameIsAmbiguous('SHARED'),
    'SHARED is ambiguous'
);

ok(
    !$annotation->nameIsStandardName('SHARED'),
    'SHARED is not a standard name'
);

ok(
    !$annotation->nameIsAmbiguous('ACT1'),
    'ACT1 is unambiguous'
);

ok(
    !$annotation->nameIsAmbiguous('TUB1'),
    'TUB1 is unambiguous'
);

sub checkResolution {

    my ($description, $input, $expected) = @_;

    subtest $description => sub {

        my @query = @{$input};

        my ($ids, $mapping) =
            $termFinder->__determineDatabaseIdsFromGenes(
                \@query
            );

        is_deeply(
            [sort @{$ids}],
            [sort keys %{$expected}],
            'Correct database IDs retained'
        );

        is_deeply(
            $mapping,
            $expected,
            'Correct original-name mapping retained'
        );

        done_testing();
    };
}

my $expected = {
    DBID1 => 'ACT1',
    DBID2 => 'TUB1'
};

# Baseline without ambiguous aliases.

checkResolution(
    'Two valid genes',
    [qw(ACT1 TUB1)],
    $expected
);

# All six permutations of two valid genes
# and one ambiguous alias.

my @permutations = (
    [qw(SHARED ACT1 TUB1)],
    [qw(ACT1 SHARED TUB1)],
    [qw(ACT1 TUB1 SHARED)],
    [qw(TUB1 SHARED ACT1)],
    [qw(TUB1 ACT1 SHARED)],
    [qw(SHARED TUB1 ACT1)]
);

foreach my $query (@permutations) {

    checkResolution(
        join(', ', @{$query}),
        $query,
        $expected
    );
}

# Additional boundary conditions.

checkResolution(
    'Only an ambiguous alias',
    [qw(SHARED)],
    {}
);

checkResolution(
    'Repeated ambiguous alias after valid gene',
    [qw(ACT1 SHARED SHARED)],
    { DBID1 => 'ACT1' }
);

checkResolution(
    'Repeated ambiguous alias before valid gene',
    [qw(SHARED SHARED ACT1)],
    { DBID1 => 'ACT1' }
);

checkResolution(
    'Valid gene repeated after ambiguous alias',
    [qw(ACT1 SHARED ACT1)],
    { DBID1 => 'ACT1' }
);


subtest 'Warning mode distinguishes a standard name from an alias' => sub {
    local $GO::TermFinder::WARNINGS = 1;
    my $diagnostics = '';
    open my $stdout, '>', \$diagnostics or die "Cannot capture diagnostics: $!";
    my @found;
    {
        local *STDOUT = $stdout;
        @found = $termFinder->findTerms(genes => [qw(SHARED CDC8 TUB1)], correction => 'none');
    }
    is_deeply($found[0]{ANNOTATED_GENES}, { DBID2 => 'TUB1', DBID3 => 'CDC8' },
        'The standard name takes precedence and the unresolved alias is discarded');
    is($found[0]{PVALUE}, 1, 'A term annotating the entire background has a p-value of one');
    like($diagnostics, qr/SHARED is an ambiguous name.*ambiguous alias, it will not be used/s,
        'The unresolved alias warning describes why it is omitted');
    like($diagnostics, qr/CDC8 is an ambiguous name.*used as a standard name/s,
        'The standard name warning describes how it was resolved');
};

done_testing();
