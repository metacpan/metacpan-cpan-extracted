
#!/usr/bin/perl

use strict;
use warnings;

use Test::More tests => 12;
use File::Temp qw(tempfile);

use GO::OntologyProvider::OboParser;

# Regression test for GTF-007:
# Obsolete terms must be excluded regardless of the
# ordering of is_obsolete and namespace tags.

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
name: active term
namespace: biological_process
is_a: GO:0008150

[Term]
id: GO:9000002
name: obsolete term conventional order
namespace: biological_process
is_obsolete: true
is_a: GO:0008150

[Term]
id: GO:9000003
name: obsolete term reversed order
is_obsolete: true
namespace: biological_process
is_a: GO:0008150

[Term]
id: GO:9000004
name: active term following obsolete terms
namespace: biological_process
is_a: GO:0008150

[Term]
id: GO:9000005
name: explicitly non-obsolete term
namespace: biological_process
is_obsolete: false
is_a: GO:0008150

[Term]
id: GO:9000006
name: term in another namespace
namespace: molecular_function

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
    'Ordinary active term is retained'
);

ok(
    !defined $ontology->nodeFromId('GO:9000002'),
    'Obsolete term with conventional tag order is excluded'
);

ok(
    !defined $ontology->nodeFromId('GO:9000003'),
    'Obsolete term with reversed tag order is excluded'
);

ok(
    defined $ontology->nodeFromId('GO:9000004'),
    'Obsolete flag is reset for subsequent active terms'
);

ok(
    defined $ontology->nodeFromId('GO:9000005'),
    'Explicitly non-obsolete term is retained'
);

ok(
    !defined $ontology->nodeFromId('GO:9000006'),
    'Term from another namespace is excluded'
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
    GO:9000004
    GO:9000005
);

my @observed = sort map { $_->goid }
    $ontology->allNodes;

is_deeply(
    \@observed,
    \@expected,
    'Ontology contains exactly the expected GO IDs'
);

my @children = sort map { $_->goid }
    $ontology->nodeFromId('GO:0008150')->childNodes;

is_deeply(
    \@children,
    [qw(GO:9000001 GO:9000004 GO:9000005)],
    'Only active terms are children of the process root'
);
