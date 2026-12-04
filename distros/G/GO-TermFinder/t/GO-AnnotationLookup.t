use strict;
use warnings;
use File::Temp qw(tempfile);
use Test::More;
use GO::AnnotationProvider::AnnotationParser;
use GO::Utils::General qw(CategorizeGenes);

my $class = 'GO::AnnotationProvider::AnnotationParser';
my $annotations = $class->new(annotationFile => 't/gene_association.test');

sub rejects {
    my ($description, $operation, $diagnostic) = @_;
    my $returned = eval { $operation->(); 1 };
    my $error = $@;
    ok(!$returned, "$description raises an exception");
    like($error, $diagnostic, "$description identifies the problem");
}

subtest 'Standard names and database IDs' => sub {
    is($annotations->databaseName, 'GOTF', 'The parser exposes the database name');
    is($annotations->standardNameByDatabaseId('dbid4'), 'GENE4', 'Unique IDs map case-insensitively');
    is($annotations->standardNameByDatabaseId('DBID1'), 'GENE1', 'Exact uppercase ID resolves');
    is($annotations->standardNameByDatabaseId('dbid1'), 'gene1', 'Exact lowercase ID resolves separately');
    is($annotations->standardNameByDatabaseId('absent'), undef, 'Unknown ID returns undefined');
    rejects('Missing database ID', sub { $annotations->standardNameByDatabaseId() }, qr/supply a databaseId/);
    rejects('Ambiguous database ID casing', sub { $annotations->standardNameByDatabaseId('DbId1') },
        qr/ambiguous as a databaseId/);

    is($annotations->standardNameByName('GeNe4'), 'GENE4', 'Unique aliases map to the standard name');
    is($annotations->standardNameByName('Gene5'), 'GENE6', 'An exact alias resolves the casing ambiguity');
    is($annotations->standardNameByName('absent'), undef, 'Unknown name returns undefined');
    rejects('Ambiguous alias', sub { $annotations->standardNameByName('ALIAS1') }, qr/ambiguous name/);
    rejects('Missing name', sub { $annotations->standardNameByName() }, qr/supply a name/);

    is_deeply($annotations->goIdsByStandardName(standardName => 'gene1', aspect => 'C'),
        ['GO:1005743'], 'A case-matched standard name returns the GO identifiers');
    is_deeply($annotations->goIdsByStandardName(standardName => 'gene1', aspect => 'P'),
        [], 'A known gene with no annotation to the selected aspect has an empty list');
    is($annotations->goIdsByStandardName(standardName => 'absent', aspect => 'C'),
        undef, 'An unknown standard name returns undefined');
    rejects('Ambiguous standard name casing',
        sub { $annotations->goIdsByStandardName(standardName => 'Gene1', aspect => 'C') },
        qr/ambiguous as a standardName/);
    rejects('Ambiguous ID in GO lookup',
        sub { $annotations->goIdsByDatabaseId(databaseId => 'DbId1', aspect => 'C') },
        qr/ambiguous as a databaseId/);
};

subtest 'Lookup contracts for absent and ambiguous names' => sub {
    for my $method (qw(nameIsAmbiguous databaseIdsForAmbiguousName databaseIdByName
        databaseIdByStandardName nameIsStandardName nameIsDatabaseId)) {
        rejects("Missing input to $method", sub { $annotations->$method() }, qr/must supply/i);
    }
    for my $case (
        ['goIdsByDatabaseId', 'databaseId', 'DBID1'],
        ['goIdsByStandardName', 'standardName', 'GENE1'],
        ['goIdsByName', 'name', 'GENE1'],
    ) {
        my ($method, $key, $value) = @{$case};
        for my $invalid (undef, '') {
            rejects("Absent $key to $method", sub { $annotations->$method(aspect => 'C', $key => $invalid) },
                qr/provide a value for the '\Q$key\E' argument/);
        }
        rejects("Missing aspect to $method", sub { $annotations->$method($key => $value) },
            qr/provide a value for the 'aspect' argument/);
    }
    rejects('Shared alias in database ID lookup', sub { $annotations->databaseIdByName('ALIAS1') },
        qr/ambiguous name/);
    rejects('Shared alias in GO lookup', sub { $annotations->goIdsByName(name => 'ALIAS1', aspect => 'C') },
        qr/ambiguous name/);
    is_deeply([$annotations->databaseIdsForAmbiguousName('GENE4')], [], 'A unique name has no ambiguous matches');
    is(scalar $annotations->goIdsByDatabaseId(databaseId => 'unknown', aspect => 'C'), undef,
        'An unknown database ID has no GO identifiers');
    my @names = sort $annotations->ambiguousNames;
    is_deeply([sort $annotations->ambiguousNames], \@names, 'Repeated enumeration returns the same ambiguous names');
    ok(grep($_ eq 'ALIAS1', @names), 'The shared alias is listed among ambiguous names');
};

subtest 'Annotation presence by name and aspect' => sub {
    ok($annotations->nameIsAnnotated(name => 'ALIAS1'), 'Shared aliases are recognized without an aspect');
    ok($annotations->nameIsAnnotated(name => 'dbid4', aspect => 'C'), 'Lookup by database ID in its aspect');
    ok($annotations->nameIsAnnotated(name => 'GENE5', aspect => 'P'), 'Lookup by standard name in its aspect');
    ok($annotations->nameIsAnnotated(name => 'Gene5', aspect => 'C'), 'Lookup by unique alias in its aspect');
    ok(!$annotations->nameIsAnnotated(name => 'Gene5', aspect => 'F'), 'Known alias lacks annotation in another aspect');
    ok(!$annotations->nameIsAnnotated(name => 'absent', aspect => 'F'), 'An unknown name is unannotated in a selected aspect');
    ok(!$annotations->nameIsAnnotated(name => 'absent'), 'An unknown name is unannotated overall');
    rejects('Missing annotation name', sub { $annotations->nameIsAnnotated() }, qr/supply a name/);

    my @grouped = ([], [], []);
    CategorizeGenes(
        annotation => $annotations, genes => [qw(ALIAS1 GeNe4 absent)],
        ambiguous => $grouped[0], unambiguous => $grouped[1], notFound => $grouped[2],
    );
    is_deeply(\@grouped, [['ALIAS1'], ['GeNe4'], ['absent']], 'Gene categorization separates all three cases');

    ok($annotations->nameIsAnnotated(name => 'ALIAS1', aspect => 'P'),
        'A shared alias is annotated when a later candidate matches the aspect');
    ok($annotations->nameIsAnnotated(name => 'ALIAS1', aspect => 'C'),
        'A shared alias is annotated when the first candidate matches the aspect');
    ok(!$annotations->nameIsAnnotated(name => 'ALIAS1', aspect => 'F'),
        'A shared alias is unannotated when no candidate matches the aspect');
};

subtest 'Missing input and GAF validation limits' => sub {
    my $usage = '';
    {
        open my $output, '>', \$usage or die "Cannot open scalar output: $!";
        local *STDOUT = $output;
        my $returned = eval { $class->new(); 1 };
        ok(!$returned && length($@), 'Constructor rejects calls without an input file');
    }
    like($usage, qr/An annotationFile or objectFile argument must be provided/, 'Missing input prints its usage diagnostic');

    my ($gaf, $path) = tempfile(SUFFIX => '.gaf', UNLINK => 1);
    print {$gaf} "!gaf-version: 2.2\n";
    print {$gaf} join("\t", 'GOTF', 'DB1', 'GENE1', 'one|two|three', 'GO:9000001',
        'PMID:1', '', '', 'P', '', '', 'gene', 'taxon:1|taxon:2|taxon:3', '20261202', 'GOTF', '', ''), "\n";
    close $gaf or die "Cannot close $path: $!";
    my $errors = join "\n", @{$class->ValidateFile(annotationFile => $path)};
    like($errors, qr/Line 2 : column 3 .* more than the allowed 2/, 'Validator rejects excess qualifiers');
    like($errors, qr/Line 2 : column 6 .* instead of 1/, 'Validator rejects missing evidence');
    like($errors, qr/Line 2 : column 12 .* more than the allowed 2/, 'Validator rejects excess taxa');
};


subtest 'Gene categorization requires defined inputs' => sub {
    my %args = (
        annotation => bless({}, 'UnusedAnnotationProvider'),
        genes => [], ambiguous => [], unambiguous => [], notFound => [],
    );
    for my $key (sort keys %args) {
        my %missing = %args;
        delete $missing{$key};
        rejects("Missing $key", sub { CategorizeGenes(%missing) }, qr/provide a \Q$key\E argument/);
        rejects("Undefined $key", sub { CategorizeGenes(%args, $key => undef) }, qr/provide a \Q$key\E argument/);
    }
    CategorizeGenes(%args);
    is_deeply([@args{qw(ambiguous unambiguous notFound)}], [[], [], []],
        'No gene names leaves all output lists empty');
};

subtest 'Usage and the presence checks distinguish known and empty names' => sub {
    my $usage = '';
    open my $stdout, '>', \$usage or die "Cannot capture usage: $!";
    {
        local *STDOUT = $stdout;
        $class->Usage();
    }
    like($usage, qr/->new\(annotationFile/, 'Usage can be printed without an error message');
    rejects('An empty annotation name', sub { $annotations->nameIsAnnotated(name => '') }, qr/supply a name/);
    ok($annotations->nameIsAnnotated(name => 'GENE4'), 'A known unambiguous name is recognized without an aspect');
    ok(!$annotations->nameIsAnnotated(name => 'DBID4', aspect => 'F'),
        'A recognized database ID can lack annotations in the requested aspect');
};

done_testing();
