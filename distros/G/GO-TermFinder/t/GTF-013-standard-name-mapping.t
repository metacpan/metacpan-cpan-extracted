
#!/usr/bin/perl

use strict;
use warnings;

use Test::More tests => 20;
use File::Temp qw(tempfile);
use GO::AnnotationProvider::AnnotationParser;

# Regression test for GTF-013:
# databaseIdByStandardName must use the resolved
# standard name when looking up the database ID.
#
# This bug was identified in a FIXME comment in the
# author's March 2010 CVS working directory.

# Create a controlled annotation fixture with
# unambiguous names of different capitalizations,
# and two names that differ only in case.

my ($fh, $filename) = tempfile(
    SUFFIX => '.gaf',
    UNLINK => 1
);

my @genes = (
    ['DBID1', 'ACT1',  'ALIAS1'],
    ['DBID2', 'tub1',  'ALIAS2'],
    ['DBID3', 'Cdc8',  'ALIAS3'],
    ['DBID4', 'GENE1', 'ALIAS4'],
    ['DBID5', 'gene1', 'ALIAS5']
);

foreach my $gene (@genes) {

    my ($id, $name, $alias) = @{$gene};

    print {$fh} join(
        "\t",
        'GOTF',
        $id,
        $name,
        '',
        'GO:0005743',
        'PMID:2167309',
        'TAS',
        '',
        'C',
        '',
        $alias,
        'gene',
        'taxon:4932',
        '20010118',
        'GOTF'
    ), "\n";
}

close $fh or die "Cannot close annotation file: $!";

my $annotation =
    GO::AnnotationProvider::AnnotationParser->new(
        annotationFile => $filename
    );

isa_ok(
    $annotation,
    'GO::AnnotationProvider::AnnotationParser'
);

is(
    $annotation->numAnnotatedGenes,
    5,
    'All five genes loaded'
);

# Unambiguous uppercase canonical name.

foreach my $name ('ACT1', 'act1', 'Act1', 'aCt1') {

    is(
        $annotation->databaseIdByStandardName($name),
        'DBID1',
        "$name resolves to DBID1"
    );
}

# Unambiguous lowercase canonical name.

foreach my $name ('tub1', 'TUB1', 'Tub1') {

    is(
        $annotation->databaseIdByStandardName($name),
        'DBID2',
        "$name resolves to DBID2"
    );
}

# Unambiguous mixed-case canonical name.

foreach my $name ('Cdc8', 'CDC8', 'cdc8') {

    is(
        $annotation->databaseIdByStandardName($name),
        'DBID3',
        "$name resolves to DBID3"
    );
}

# Exact capitalization resolves case ambiguity.

is(
    $annotation->databaseIdByStandardName('GENE1'),
    'DBID4',
    'Exact uppercase match resolves ambiguity'
);

is(
    $annotation->databaseIdByStandardName('gene1'),
    'DBID5',
    'Exact lowercase match resolves ambiguity'
);

# Non-exact capitalization remains ambiguous.

foreach my $name ('Gene1', 'gEnE1') {

    my $success = eval {
        $annotation->databaseIdByStandardName($name);
        1;
    };

    my $error = $@;

    ok(
        !$success,
        "$name: ambiguous name rejected"
    );

    like(
        $error,
        qr/ambiguous as a standard name/,
        "$name: appropriate ambiguity error"
    );
}

# Unknown names and aliases should not be accepted
# by this standard-name-specific method.

is(
    $annotation->databaseIdByStandardName('UNKNOWN'),
    undef,
    'Unknown standard name returns undef'
);

is(
    $annotation->databaseIdByStandardName('ALIAS1'),
    undef,
    'Alias is not treated as a standard name'
);
