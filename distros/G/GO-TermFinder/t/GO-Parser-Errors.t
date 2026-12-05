use strict;
use warnings;
use Errno qw(EACCES EIO);
use File::Spec;
use File::Temp qw(tempdir);
use Test::More;
use GO::AnnotationProvider::AnnotationParser;
use GO::OntologyProvider::OboParser;

my $directory = tempdir(CLEANUP => 1);
my $obo_class = 'GO::OntologyProvider::OboParser';
my $gaf_class = 'GO::AnnotationProvider::AnnotationParser';

sub fixture {
    my ($filename, $content) = @_;
    my $path = File::Spec->catfile($directory, $filename);
    open my $handle, '>', $path or die "Cannot write $path: $!";
    print {$handle} $content or die "Cannot write $path: $!";
    close $handle or die "Cannot close $path: $!";
    return $path;
}

sub rejects {
    my ($label, $operation, $message) = @_;
    my $returned = eval { $operation->(); 1 };
    my $error = $@;
    ok(!$returned, "$label throws");
    like($error, $message, "$label reports the reason");
}

my $missing = File::Spec->catfile($directory, 'missing.obo');
my $valid_content = <<'OBO';
format-version: 1.2

[Term]
id: GO:0008150
name: biological_process
namespace: biological_process
OBO
my $obo = fixture('valid.obo', $valid_content);
my $wrong_suffix = fixture('ontology.txt', $valid_content);
my $bad_term = fixture('malformed.obo', $valid_content . <<'OBO');

[Term]
id: invalid
name: Broken term
namespace: biological_process
OBO

is(scalar $obo_class->new(), undef, 'OBO construction without a source returns undef');
rejects('Missing ontology', sub { $obo_class->new(ontologyFile => $missing, aspect => 'P') }, qr/does not exist/);
rejects('Directory as ontology', sub { $obo_class->new(ontologyFile => $directory, aspect => 'P') }, qr/is a directory/);
SKIP: {
    my $unreadable = fixture('unreadable.obo', $valid_content);
    skip 'File permissions cannot make a fixture unreadable for this account', 2
        unless chmod(0000, $unreadable) && !-r $unreadable;
    rejects('Unreadable ontology', sub { $obo_class->new(ontologyFile => $unreadable, aspect => 'P') },
        qr/is not readable/);
}
rejects('Wrong ontology suffix', sub { $obo_class->new(ontologyFile => $wrong_suffix, aspect => 'P') }, qr/must have a \.obo suffix/);
rejects('Missing ontology aspect', sub { $obo_class->new(ontologyFile => $obo) }, qr/pass the GO aspect/);
rejects('Unknown ontology aspect', sub { $obo_class->new(ontologyFile => $obo, aspect => 'X') }, qr/Unknown aspect name: X/);
rejects('Malformed term ID', sub { $obo_class->new(ontologyFile => $bad_term, aspect => 'P') },
    qr/No GOIDs could be extracted from 'Broken term'/);
my $dangling = fixture('dangling.obo', $valid_content . <<'OBO');

[Term]
id: GO:9000001
name: Child
namespace: biological_process
is_a: GO:9000002
OBO
rejects('Dangling parent', sub { $obo_class->new(ontologyFile => $dangling, aspect => 'P') },
    qr/parent GO:9000002 of GO:9000001 is missing/);
my @root_warnings;
{
    local $SIG{__WARN__} = sub { push @root_warnings, @_ };
    for my $case (
        ['Empty ontology', fixture('empty.obo', ''), 'P', 'biological_process'],
        ['Header-only ontology', fixture('header-only.obo', "format-version: 1.2\n"), 'P', 'biological_process'],
        ['Ontology lacks requested aspect', $obo, 'C', 'cellular_component'],
    ) {
        my ($label, $path, $aspect, $namespace) = @$case;
        rejects($label, sub { $obo_class->new(ontologyFile => $path, aspect => $aspect) },
            qr/\Q$path\E: no root found for the \Q$namespace\E aspect/);
    }
}
is_deeply(\@root_warnings, [], 'Missing roots give one exception without warnings');
{
    no warnings 'redefine';
    local *IO::File::new = sub { $! = EACCES; return undef };
    rejects('Ontology open fails after file checks', sub { $obo_class->new(ontologyFile => $obo, aspect => 'P') },
        qr/can't open file \Q$obo\E/);
}
my $ontology = $obo_class->new(ontologyFile => $obo, aspect => 'P');
ok($ontology->nodeFromId('GO:0008150'), 'Valid ontology still loads after errors');

subtest 'The OBO synthetic root is reused' => sub {
    my $path = fixture('multiple-roots.obo', <<'OBO');
format-version: 1.2

[Typedef]
id: part_of
name: part of

[Term]
id: GO:0008150
name: biological_process
namespace: biological_process

[Term]
id: GO:9000001
name: second root term
namespace: biological_process
OBO
    my $provider = $obo_class->new(ontologyFile => $path, aspect => 'P');
    my $root = $provider->rootNode;
    is($root->goid, 'GO:0003673', 'The parser creates one synthetic root');
    is($provider->numNodes, 3, 'Both terms share the same synthetic root');
    is_deeply([sort map { $_->goid } $root->childNodes], [qw(GO:0008150 GO:9000001)],
        'Both parentless terms attach to it after the leading typedef');
};

rejects('Missing annotation file', sub { $gaf_class->new(annotationFile => $missing) }, qr/cannot open/);
rejects('Missing validation input', sub { $gaf_class->ValidateFile(annotationFile => $missing) }, qr/cannot open/);

my @valid = ('TEST', 'DB1', 'GENE1', '', 'GO:0008150', 'PMID:1', 'TAS', '',
    'P', '', 'ALIAS1', 'gene', 'taxon:4932', '20261202', 'TEST');
my @conflict = @valid;
@conflict[2, 10] = ('GENE2', 'ALIAS2');
my @bad_column = @valid;
$bad_column[5] = 'PMID:1| |PMID:2';
my $clean_gaf = fixture('valid.gaf', "!fixture\n\n" . join("\t", @valid) . "\n");
is_deeply($gaf_class->ValidateFile(annotationFile => $clean_gaf), [], 'Valid annotation has no diagnostics');
my @missing_taxon = @valid;
$missing_taxon[12] = '';
my $incomplete_gaf = fixture('incomplete.gaf',
    join("\n", "TEST\tDB1", join("\t", @missing_taxon), ''));
my $incomplete_diagnostics = join "\n", @{$gaf_class->ValidateFile(annotationFile => $incomplete_gaf)};
like($incomplete_diagnostics, qr/Line 1 has 2 columns/, 'Validation diagnoses rows lacking identity fields');
like($incomplete_diagnostics, qr/Line 2 : column 12 .* less than the required 1/,
    'Validation diagnoses a missing taxon');

subtest 'Readers report a file close failure with the input path' => sub {
    my $close = IO::File->can('close');
    no warnings qw(redefine once);
    local *IO::File::close = sub {
        $close->(@_);
        $! = EIO;
        return undef;
    };
    rejects('OBO ingestion', sub { $obo_class->new(ontologyFile => $obo, aspect => 'P') },
        qr/Can't close \Q$obo\E/);
    rejects('GAF ingestion', sub { $gaf_class->new(annotationFile => $clean_gaf) },
        qr/can't close \Q$clean_gaf\E/);
    rejects('GAF validation', sub { $gaf_class->ValidateFile(annotationFile => $clean_gaf) },
        qr/cannot close \Q$clean_gaf\E/);
};

my @modern_negated = @valid;
$modern_negated[3] = 'NOT|involved_in';
push @modern_negated, '', '';
my $modern_gaf = fixture('gaf22.gaf', "!gaf-version: 2.2\n" . join("\t", @modern_negated) . "\n");
is_deeply($gaf_class->ValidateFile(annotationFile => $modern_gaf), [], 'GAF 2.2 with a negated relation validates');

my $bad_gaf = fixture('malformed.gaf', join("\n", '!fixture', '',
    join("\t", @valid), join("\t", @conflict), join("\t", @bad_column[0..13]), ''));
my $diagnostics = join "\n", @{$gaf_class->ValidateFile(annotationFile => $bad_gaf)};
like($diagnostics, qr/Line 4 : DB1 has more than one standard name/, 'Validator reports conflicting standard names');
like($diagnostics, qr/Line 4 : DB1 has more than one collections of aliases/, 'Validator reports conflicting aliases');
like($diagnostics, qr/Line 5 has 14\s*columns/, 'Validator reports the short record and its line number');
like($diagnostics, qr/Line 5 : There is a white-space only value/, 'Validator reports whitespace-only list entries');

rejects('Conflicting standard names during ingestion', sub { $gaf_class->new(annotationFile => $bad_gaf) },
    qr/databaseId DB1 maps to more than one standard name/);

my @modern = @valid;
@modern[1, 2, 3] = ('DB2', 'GENE2', 'involved_in');
push @modern, '', '';
my @invalid = (
    ["TEST\tDB_SHORT\tSHORT", 'expected at least 15 annotation columns'],
);
for my $field (
    [1, '', 'missing database ID'],
    [2, '', 'missing standard name'],
    [4, 'not-a-go-id', 'missing or invalid GO ID'],
    [8, 'X', 'missing or invalid aspect'],
) {
    my ($index, $replacement, $reason) = @$field;
    my @row = @valid;
    $row[$index] = $replacement;
    push @invalid, [join("\t", @row), $reason];
}

my $mixed_gaf = fixture('mixed.gaf', join("\n", '!fixture', join("\t", @valid),
    (map { $_->[0] } @invalid), join("\t", @modern), ''));
my (@warnings, $annotations);
{
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    $annotations = $gaf_class->new(annotationFile => $mixed_gaf);
}
is(scalar @warnings, scalar @invalid, 'Ingestion emits one warning per malformed row');
for my $index (0..$#invalid) {
    my $line = $index + 3;
    my $reason = $invalid[$index][1];
    like($warnings[$index], qr/\Q$mixed_gaf\E line $line: \Q$reason\E/, "Warning for line $line identifies the problem");
}
is($annotations->numAnnotatedGenes, 2, 'Only valid records count as annotated genes');
is_deeply([sort $annotations->allDatabaseIds], [qw(DB1 DB2)], 'Valid legacy and GAF 2.2 rows both load');
ok(!defined $annotations->databaseIdByName('SHORT'), 'A skipped row does not enter the name index');

my @zero = @valid;
@zero[1, 2] = ('0', 'ZERO_GENE');
my $zero_gaf = fixture('zero.gaf', join("\t", @zero) . "\n");
my $zero = $gaf_class->new(annotationFile => $zero_gaf);
is($zero->databaseIdByName('zero_gene'), '0', 'Case-insensitive lookup retains a database ID of zero');
is_deeply($zero->goIdsByDatabaseId(databaseId => '0', aspect => 'P'), ['GO:0008150'], 'Zero ID retrieves annotations');
is_deeply($zero->goIdsByName(name => '0', aspect => 'P'), ['GO:0008150'], 'Zero is accepted as a name');
is_deeply($zero->goIdsByStandardName(standardName => 'ZERO_GENE', aspect => 'P'), ['GO:0008150'],
    'A standard name resolves annotations for a zero database ID');

done_testing();
