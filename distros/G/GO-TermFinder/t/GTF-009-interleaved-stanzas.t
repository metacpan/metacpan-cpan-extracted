
#!/usr/bin/perl

use strict;
use warnings;

use Test::More tests => 12;
use File::Temp qw(tempfile);

use GO::OntologyProvider::OboParser;

# Regression test for GTF-009:
# Non-term stanzas must be skipped rather than
# terminating the parsing of the ontology.

my ($fh, $filename) = tempfile(
    SUFFIX => '.obo',
    UNLINK => 1
);

print {$fh} <<'OBO';
format-version: 1.2

[Term]
id: GO:0008150
name: biological_process
namespace: biological_process

[Term]
id: GO:9000001
name: term before first typedef
namespace: biological_process
is_a: GO:0008150

[Typedef]
id: part_of
name: part of
is_transitive: true

[Term]
id: GO:9000002
name: term after first typedef
namespace: biological_process
relationship: part_of GO:9000001

[Typedef]
id: regulates
name: regulates

[Term]
id: GO:9000003
name: term after second typedef
namespace: biological_process
is_a: GO:9000002

[Typedef]
id: positively_regulates
name: positively regulates
is_a: regulates

OBO

close $fh or die "Cannot close $filename: $!";

my $ontology =
    GO::OntologyProvider::OboParser->new(
        ontologyFile => $filename,
        aspect       => 'P'
    );

isa_ok(
    $ontology,
    'GO::OntologyProvider::OboParser'
);

is(
    $ontology->rootNode->goid,
    'GO:0003673',
    'Artificial ontology root is present'
);

ok(
    defined $ontology->nodeFromId('GO:0008150'),
    'Biological process root is retained'
);

ok(
    defined $ontology->nodeFromId('GO:9000001'),
    'Term before first typedef is retained'
);

ok(
    defined $ontology->nodeFromId('GO:9000002'),
    'Term after first typedef is retained'
);

ok(
    defined $ontology->nodeFromId('GO:9000003'),
    'Term after second typedef is retained'
);

is(
    $ontology->numNodes,
    5,
    'Ontology contains exactly five nodes'
);

my @expected = sort qw(
    GO:0003673
    GO:0008150
    GO:9000001
    GO:9000002
    GO:9000003
);

my @observed = sort map { $_->goid }
    $ontology->allNodes;

is_deeply(
    \@observed,
    \@expected,
    'All expected terms and no typedefs are retained'
);

sub parentIds {
    my ($ontology, $goid) = @_;

    my $node = $ontology->nodeFromId($goid);

    return [] unless defined $node;

    return [
        sort map { $_->goid } $node->parentNodes
    ];
}

sub childIds {
    my ($ontology, $goid) = @_;

    my $node = $ontology->nodeFromId($goid);

    return [] unless defined $node;

    return [
        sort map { $_->goid } $node->childNodes
    ];
}

is_deeply(
    parentIds($ontology, 'GO:9000001'),
    ['GO:0008150'],
    'Parent relationship before typedef is retained'
);

is_deeply(
    parentIds($ontology, 'GO:9000002'),
    ['GO:9000001'],
    'Part_of relationship across typedef is retained'
);

is_deeply(
    parentIds($ontology, 'GO:9000003'),
    ['GO:9000002'],
    'Is_a relationship across second typedef is retained'
);

is_deeply(
    childIds($ontology, 'GO:9000001'),
    ['GO:9000002'],
    'Reciprocal child relationship is constructed'
);
