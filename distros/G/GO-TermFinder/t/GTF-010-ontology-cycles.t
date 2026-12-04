
#!/usr/bin/perl

use strict;
use warnings;

use Test::More tests => 10;
use File::Temp qw(tempfile);

use GO::OntologyProvider::OboParser;

# Regression test for GTF-010:
# Reject cyclic ontology paths without rejecting
# legitimate directed acyclic graphs.

sub parseOntology {

    my ($terms) = @_;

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

OBO

    foreach my $term (@{$terms}) {

        my ($id, @parents) = @{$term};

        print {$fh} "[Term]\n";
        print {$fh} "id: $id\n";
        print {$fh} "name: synthetic term $id\n";
        print {$fh} "namespace: biological_process\n";

        foreach my $parent (@parents) {
            print {$fh} "is_a: $parent\n";
        }

        print {$fh} "\n";
    }

    close $fh or die "Cannot close $filename: $!";

    my ($ontology, $error);

    {
        # Protect against unbounded recursion in the
        # original, unpatched implementation.

        local $SIG{__WARN__} = sub {

            my ($warning) = @_;

            if ($warning =~ /Deep recursion/i) {
                die "TEST GUARD: deep recursion\n";
            }

            warn $warning;
        };

        local $SIG{ALRM} = sub {
            die "TEST GUARD: parser timed out\n";
        };

        eval {
            alarm 3;

            $ontology =
                GO::OntologyProvider::OboParser->new(
                    ontologyFile => $filename,
                    aspect       => 'P'
                );
        };

        $error = $@;

        alarm 0;
    }

    return ($ontology, $error);
}

# Case 1: Ordinary acyclic hierarchy.

my ($linear, $linearError) = parseOntology([
    ['GO:9000001', 'GO:0008150'],
    ['GO:9000002', 'GO:9000001'],
]);

is(
    $linearError,
    '',
    'Linear ontology parses without error'
);

is(
    defined($linear) ? $linear->numNodes : undef,
    4,
    'Linear ontology contains four nodes'
);

# Case 2: Diamond-shaped DAG.
# A shared ancestor must not be mistaken for a cycle.

my ($diamond, $diamondError) = parseOntology([
    ['GO:9000001', 'GO:0008150'],
    ['GO:9000002', 'GO:0008150'],
    ['GO:9000003', 'GO:9000001', 'GO:9000002'],
]);

is(
    $diamondError,
    '',
    'Diamond-shaped DAG parses without error'
);

is(
    defined($diamond) ? $diamond->numNodes : undef,
    5,
    'Diamond-shaped DAG contains five nodes'
);

# Case 3: Self-referencing term.

my ($selfCycle, $selfError) = parseOntology([
    ['GO:9000001', 'GO:0008150', 'GO:9000001'],
]);

ok(
    !defined $selfCycle,
    'Self-referencing ontology is rejected'
);

like(
    $selfError,
    qr/^Cycle in ontology involving GO:\d+/,
    'Self-reference produces explicit cycle error'
);

# Case 4: Two-node cycle.

my ($twoCycle, $twoError) = parseOntology([
    ['GO:9000001', 'GO:0008150', 'GO:9000002'],
    ['GO:9000002', 'GO:9000001'],
]);

ok(
    !defined $twoCycle,
    'Two-node cyclic ontology is rejected'
);

like(
    $twoError,
    qr/^Cycle in ontology involving GO:\d+/,
    'Two-node cycle produces explicit cycle error'
);

# Case 5: Three-node cycle with a descendant
# outside the cycle.

my ($threeCycle, $threeError) = parseOntology([
    ['GO:9000001', 'GO:0008150', 'GO:9000003'],
    ['GO:9000002', 'GO:9000001'],
    ['GO:9000003', 'GO:9000002'],
    ['GO:9000004', 'GO:9000003'],
]);

ok(
    !defined $threeCycle,
    'Three-node cyclic ontology is rejected'
);

like(
    $threeError,
    qr/^Cycle in ontology involving GO:\d+/,
    'Three-node cycle produces explicit cycle error'
);
