
#!/usr/bin/perl

use strict;
use warnings;

use Test::More tests => 18;
use File::Temp qw(tempfile);

use GO::AnnotationProvider::AnnotationParser;

# Regression test for GTF-001:
# NOT must be recognized as an individual qualifier
# within a pipe-delimited list of qualifiers.

my @cases = (
    ['',                      1],
    ['NOT',                   0],
    ['contributes_to',        1],
    ['colocalizes_with',      1],
    ['NOT|contributes_to',    0],
    ['NOT|colocalizes_with',  0],
    ['contributes_to|NOT',    0],
    ['colocalizes_with|NOT',  0],
);

my $positiveGoid = 'GO:0005743';
my $testGoid     = 'GO:0005886';

my ($fh, $filename) = tempfile(UNLINK => 1);

print {$fh} "! Synthetic annotations for GTF-001\n";

sub writeAnnotation {
    my ($fh, $id, $name, $qualifier, $goid, $aspect) = @_;

    print {$fh} join("\t",
        'GOTF',
        $id,
        $name,
        $qualifier,
        $goid,
        'PMID:2167309',
        'IDA',
        '',
        $aspect,
        '',
        '',
        'gene',
        'taxon:4932',
        '20010118',
        'GOTF'
    ), "\n";
}

for my $i (0 .. $#cases) {
    my ($qualifier, $expected) = @{$cases[$i]};

    my $id   = 'DBID' . ($i + 1);
    my $name = 'GENE' . ($i + 1);

    # Every gene has an unconditional positive annotation.
    writeAnnotation(
        $fh, $id, $name, '', $positiveGoid, 'C'
    );

    # The second annotation tests qualifier handling.
    writeAnnotation(
        $fh, $id, $name, $qualifier, $testGoid, 'C'
    );
}

close $fh or die "Cannot close $filename: $!";

my $annotations =
    GO::AnnotationProvider::AnnotationParser->new(
        annotationFile => $filename
    );

isa_ok(
    $annotations,
    'GO::AnnotationProvider::AnnotationParser'
);

is(
    $annotations->numAnnotatedGenes,
    scalar(@cases),
    'All test genes retain their positive annotations'
);

for my $i (0 .. $#cases) {
    my ($qualifier, $expected) = @{$cases[$i]};

    my $id = 'DBID' . ($i + 1);

    my $label = length($qualifier)
        ? $qualifier
        : '(empty qualifier)';

    my $goids = $annotations->goIdsByDatabaseId(
        databaseId => $id,
        aspect     => 'C'
    );

    my %observed = map { $_ => 1 } @{$goids};

    ok(
        exists $observed{$positiveGoid},
        "$label: unconditional positive annotation retained"
    );

    is(
        exists($observed{$testGoid}) ? 1 : 0,
        $expected,
        "$label: test annotation handled correctly"
    );
}
