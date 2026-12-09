use strict;
use warnings;
use File::Copy qw(copy);
use File::Spec;
use File::Temp qw(tempdir);
use Test::More;
use GO::AnnotationProvider::AnnotationParser;
use GO::OntologyProvider::OboParser;
use GO::TermFinder;

my $directory = tempdir(CLEANUP => 1);
my $obo_file = File::Spec->catfile($directory, 'test.obo');
my $gaf_file = File::Spec->catfile($directory, 'test.gaf');

open my $obo, '>', $obo_file or die "Cannot write $obo_file: $!";
print {$obo} <<'OBO';
format-version: 1.2

[Term]
id: GO:0008150
name: biological_process
namespace: biological_process

[Term]
id: GO:9000001
name: test process
namespace: biological_process
alt_id: GO:9000002
is_a: GO:0008150
OBO
close $obo or die "Cannot close $obo_file: $!";

open my $gaf, '>', $gaf_file or die "Cannot write $gaf_file: $!";
for my $gene (
    ['DB1', 'GENE1', 'GO:9000002', 'FIRST'],
    ['DB2', 'GENE2', 'GO:9000001', 'SECOND'],
    ['DB3', 'GENE3', 'GO:0008150', ''],
    ['DB4', 'GENE4', 'GO:0008150', ''],
) {
    my ($id, $symbol, $term, $alias) = @$gene;
    print {$gaf} join("\t", 'TEST', $id, $symbol, '', $term, 'PMID:1', 'TAS',
        '', 'P', '', $alias, 'gene', 'taxon:4932', '20261202', 'TEST'), "\n";
}
close $gaf or die "Cannot close $gaf_file: $!";

my $obo_class = 'GO::OntologyProvider::OboParser';
my $gaf_class = 'GO::AnnotationProvider::AnnotationParser';
my $ontology = $obo_class->new(ontologyFile => $obo_file, aspect => 'P');
my $annotations = $gaf_class->new(annotationFile => $gaf_file);

my $ontology_path = $ontology->serializeToDisk;
is($ontology_path, "$obo_file.obj", 'Ontology defaults to a sidecar object file');
my $annotation_path = File::Spec->catfile($directory, 'annotations.obj');
is($annotations->serializeToDisk(filename => $annotation_path), $annotation_path,
    'Annotations can be saved under an explicit filename');
ok(-s $ontology_path && -s $annotation_path, 'Both serialized objects exist');

my $reloaded_ontology = $obo_class->new(objectFile => $ontology_path);
my $reloaded_annotations = $gaf_class->new(objectFile => $annotation_path);
is($reloaded_ontology->numNodes, $ontology->numNodes, 'Reload preserves the ontology node inventory');
my $alternate = $reloaded_ontology->nodeFromId('GO:9000002');
is($alternate->goid, 'GO:9000001', 'Reload preserves alternative identifiers');
is_deeply([sort map { $_->goid } $alternate->ancestors], [qw(GO:0003673 GO:0008150)],
    'Reload preserves ancestor paths');
is($reloaded_annotations->numAnnotatedGenes, 4, 'Reload preserves the background gene count');
is($reloaded_annotations->databaseIdByName('first'), 'DB1', 'Reload preserves case-insensitive aliases');
is_deeply($reloaded_annotations->goIdsByDatabaseId(databaseId => 'DB1', aspect => 'P'),
    ['GO:9000002'], 'Reload preserves the source annotation');

my $finder = GO::TermFinder->new(ontologyProvider => $reloaded_ontology,
    annotationProvider => $reloaded_annotations, aspect => 'P');
my ($result) = $finder->findTerms(genes => [qw(FIRST SECOND)], correction => 'bonferroni');
is($result->{NODE}->goid, 'GO:9000001', 'Reloaded providers work together in enrichment');
is_deeply($result->{ANNOTATED_GENES}, { DB1 => 'FIRST', DB2 => 'SECOND' },
    'Enrichment retains the names that the caller supplied');
cmp_ok(abs($result->{CORRECTED_PVALUE} - 1/6), '<', 1e-12, 'Reloaded providers reproduce the exact p-value');

my $broken = File::Spec->catfile($directory, 'invalid.obj');
open my $invalid, '>', $broken or die "Cannot write $broken: $!";
print {$invalid} "invalid object contents\n";
close $invalid or die "Cannot close $broken: $!";
for my $class ($obo_class, $gaf_class) {
    my $returned = eval { $class->new(objectFile => $broken); 1 };
    my $error = $@;
    ok(!$returned && length($error), "$class rejects an invalid object file with an exception");
}

my $branching_file = File::Spec->catfile($directory, 'branching.obo');
open my $branching, '>', $branching_file or die "Cannot write $branching_file: $!";
print {$branching} <<'OBO';
format-version: 1.2

[Term]
id: GO:9000004
name: descendant
namespace: biological_process
is_a: GO:9000003

[Term]
id: GO:9000003
name: shared child
namespace: biological_process
is_a: GO:9000002
relationship: part_of GO:9000001

[Term]
id: GO:9000002
name: longer branch
namespace: biological_process
is_a: GO:9000001

[Term]
id: GO:9000001
name: shorter branch
namespace: biological_process
is_a: GO:0008150

[Term]
id: GO:0008150
name: biological_process
namespace: biological_process
OBO
close $branching or die "Cannot close $branching_file: $!";
my $branched = $obo_class->new(ontologyFile => $branching_file, aspect => 'P');
my $shared = $branched->nodeFromId('GO:9000003');
my $descendant = $branched->nodeFromId('GO:9000004');
my @expected_paths = (
    [qw(GO:0003673 GO:0008150 GO:9000001 GO:9000002)],
    [qw(GO:0003673 GO:0008150 GO:9000001)],
);
is_deeply(
    [map { [map { $_->goid } @$_] } $descendant->pathsToRoot],
    [map { [@$_, 'GO:9000003'] } @expected_paths],
    'Descendant extends each path through a shared parent',
);
is_deeply(
    [map { [map { $_->goid } @$_] } $shared->pathsToRoot],
    \@expected_paths,
    'Reusing the shared parent retains its own paths and parent order',
);
is_deeply(
    [sort map { $_->goid } $shared->parentNodes],
    [qw(GO:9000001 GO:9000002)],
    'Both relationship types retain their direct parent links',
);
is($descendant->lengthOfShortestPathToRoot, 4, 'The shorter path to the root is preserved');
is($descendant->lengthOfLongestPathToRoot, 5, 'The longer path to the root is preserved');

subtest 'Provider output paths and printed ontology' => sub {
    my $copy = File::Spec->catfile($directory, 'ontology-copy.obj');
    is($reloaded_ontology->serializeToDisk(filename => $copy), $copy,
        'The ontology can be saved under an explicit filename');
    is($annotations->serializeToDisk, "$gaf_file.obj",
        'Annotations default to an object file beside the input');
    ok(-s $copy && -s "$gaf_file.obj", 'Both output files contain serialized data');

    my $text = '';
    open my $capture, '>', \$text or die "Cannot open scalar output: $!";
    {
        local *STDOUT = $capture;
        $reloaded_ontology->printOntology;
    }
    is($text, <<'TREE', 'The printed ontology follows the tree and uses primary identifiers');
Gene_Ontology ; GO:0003673
 biological_process ; GO:0008150
  test process ; GO:9000001
TREE
};

subtest 'Default serialization preserves an existing object suffix' => sub {
    for my $fixture (
        [$obo_class, 'ontologyFile', $obo_file, aspect => 'P'],
        [$gaf_class, 'annotationFile', $gaf_file],
    ) {
        my ($class, $source_arg, $source, @options) = @{$fixture};
        my $input = "$source.obj-source.obj";
        copy($source, $input) or die "Cannot copy $source to $input: $!";
        my $loaded = $class->new($source_arg => $input, @options);
        my @targets;
        {
            no strict 'refs';
            no warnings 'redefine';
            local *{"${class}::nstore"} = sub { push @targets, $_[1]; return 1 };
            is($loaded->serializeToDisk, $input, 'The default uses the existing .obj suffix');
        }
        is_deeply(\@targets, [$input], 'The chosen path is passed to Storable');
        is(-s $input, -s $source, 'The temporary source was preserved by the test double');
    }
};

subtest 'Provider serialization cannot write to a missing directory' => sub {
    my $missing = File::Spec->catfile($directory, 'absent', 'provider.obj');
    for my $provider ($reloaded_ontology, $reloaded_annotations) {
        my $returned = eval { $provider->serializeToDisk(filename => $missing); 1 };
        ok(!$returned, 'Serialization reports failure for ' . ref($provider));
        like($@, qr/\Q$missing\E/, 'The error identifies the destination');
        ok(!-e $missing, 'The failed write creates no object file');
    }
};

subtest 'Providers diagnose an unsuccessful Storable write' => sub {
    my $failed = File::Spec->catfile($directory, 'failed.obj');
    no warnings qw(redefine once);
    local *GO::OntologyProvider::OboParser::nstore = sub { return undef };
    local *GO::AnnotationProvider::AnnotationParser::nstore = sub { return undef };
    for my $provider ($ontology, $annotations) {
        eval { $provider->serializeToDisk(filename => $failed) };
        like($@, qr/could not serialize itself to \Q$failed\E/, ref($provider) . ' diagnoses a failed write');
    }
    ok(!-e $failed, 'A failed store leaves no output file');
};

subtest 'Incomplete provider subclasses identify missing methods' => sub {
    {
        # These deliberately incomplete subclasses are local test fixtures.
        package TestAnnotationProvider; ## no critic (Modules::RequireFilenameMatchesPackage)
        our @ISA = ('GO::AnnotationProvider');

        package TestOntologyProvider; ## no critic (Modules::RequireFilenameMatchesPackage)
        our @ISA = ('GO::OntologyProvider');
    }
    for my $interface (
        ['TestAnnotationProvider', qw(nameIsAmbiguous databaseIdsForAmbiguousName ambiguousNames
            goIdsByDatabaseId goIdsByStandardName goIdsByName standardNameByDatabaseId
            databaseIdByStandardName databaseIdByName standardNameByName nameIsStandardName
            nameIsDatabaseId nameIsAnnotated databaseName numAnnotatedGenes allDatabaseIds allStandardNames)],
        ['TestOntologyProvider', qw(allNodes rootNode nodeFromId numNodes)],
    ) {
        my ($class, @methods) = @{$interface};
        my $provider = bless {}, $class;
        for my $method (@methods) {
            eval { $provider->$method() };
            like($@, qr/\Q$class\E has not implemented the required method \Q$method\E\(\)/,
                "$class diagnoses $method");
        }
    }
};

done_testing();
