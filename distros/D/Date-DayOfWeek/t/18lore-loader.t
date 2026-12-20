use strict;
use warnings;
use Test::More;
use File::Spec;
use FindBin;
use lib File::Spec->catdir( $FindBin::Bin, 'data', 'lib' );

use Date::DayOfWeek::DataFile qw( find_data_files read_data_file );
use Date::DayOfWeek::Lore qw( lore_names lore_data validate_lore );

# Issue #52: the data file format and loader. The test-only files are in
# t/data/lib/Date/DayOfWeek/Lore/.

# --- Finding and reading files ---
my $files = find_data_files('Lore');
for my $name (qw( test_wedding test_shapes test_broken test_misnamed )) {
    ok( $files->{$name}, "found $name.json on \@INC" );
}
ok( ( grep { $_ eq 'test_wedding' } lore_names() ), 'lore_names lists test_wedding' );
is_deeply( [ lore_names() ], [ sort( lore_names() ) ], 'lore_names is sorted' );

eval { find_data_files() };
like( $@, qr/^find_data_files\(\) needs a kind/, 'find_data_files with no kind' );
eval { find_data_files('lore') };
like( $@, qr/^find_data_files\(\) needs a kind/, 'find_data_files with a lower-case kind' );
eval { read_data_file() };
like( $@, qr/^read_data_file\(\) needs a file name/, 'read_data_file with no name' );
eval { read_data_file('/no/such/file.json') };
like( $@, qr/^Cannot read data file \/no\/such\/file\.json/, 'read_data_file: missing file' );
eval { read_data_file( $files->{test_broken} ) };
like( $@, qr/^Data file .*test_broken\.json is not valid JSON: /, 'read_data_file: bad JSON' );

# --- Loading a tradition ---
my $w = lore_data('test_wedding');
is( $w->{title}, 'Wedding days (test copy)', 'lore_data: title' );
is( $w->{rows}{wednesday}, 'Wednesday the best day of all', 'lore_data: a row' );
ok( !exists $w->{rows}{sunday}, 'a day the tradition does not cover has no row' );

$w->{rows}{wednesday} = 'changed';
is( lore_data('test_wedding')->{rows}{wednesday}, 'Wednesday the best day of all',
    'lore_data returns a copy each time' );

my $s = lore_data('test_shapes');
is( scalar @{ $s->{rows}{sunday} }, 2, 'a row can be a list of lines' );
is( $s->{rows}{friday}{meaning}, 'fertility', 'a row can be an object with extra fields' );
ok( !$s->{verified}, 'verified can be false' );

eval { lore_data() };
like( $@, qr/^lore_data\(\) needs a tradition name/, 'lore_data with no name' );
eval { lore_data('Wedding') };
like( $@, qr/^Tradition names are lower-case letters/, 'lore_data with a capital letter' );
eval { lore_data('no_such_tradition') };
like( $@, qr/^No tradition named 'no_such_tradition'\. Known: .*test_wedding/,
    'an unknown tradition lists the known ones' );
eval { lore_data('test_broken') };
like( $@, qr/is not valid JSON/, 'lore_data on a file that is not JSON' );
eval { lore_data('test_misnamed') };
like( $@, qr/^Lore file .*test_misnamed\.json: 'name' is 'something_else' but the file is named 'test_misnamed'/,
    'the name inside must match the file name' );

# --- Validation: one rule at a time ---
sub good {
    return {
        name    => 'good',
        title   => 'Good',
        rows    => { monday => 'Monday line' },
        sources => [ { url => 'https://example.org/source', grade => 'A' } ],
    };
}
ok( validate_lore( good() ), 'the minimal tradition is valid' );

my @bad = (
    [ sub { [] },                                     qr/must be a JSON object/ ],
    [ sub { my $d = good(); delete $d->{name}; $d },  qr/missing 'name'/ ],
    [ sub { my $d = good(); delete $d->{title}; $d }, qr/missing 'title'/ ],
    [ sub { my $d = good(); delete $d->{rows}; $d },  qr/missing 'rows'/ ],
    [ sub { my $d = good(); delete $d->{sources}; $d }, qr/missing 'sources'/ ],
    [ sub { my $d = good(); $d->{sourse} = []; $d },  qr/unknown key 'sourse'/ ],
    [ sub { my $d = good(); $d->{name} = 'Bad Name'; $d }, qr/'name' must be lower-case/ ],
    [ sub { my $d = good(); $d->{title} = ''; $d },   qr/'title' must be text/ ],
    [ sub { my $d = good(); $d->{summary} = {}; $d }, qr/'summary' must be text/ ],
    [ sub { my $d = good(); $d->{cycle} = 'fortnight'; $d }, qr/unknown cycle 'fortnight'/ ],
    [ sub { my $d = good(); $d->{rows} = []; $d },    qr/'rows' must be an object/ ],
    [ sub { my $d = good(); $d->{rows} = {}; $d },    qr/'rows' is empty/ ],
    [ sub { my $d = good(); $d->{rows} = { funday => 'x' }; $d },
        qr/row 'funday' is not a position in the weekday cycle \(sunday, monday/ ],
    [ sub { my $d = good(); $d->{rows}{monday} = ''; $d },    qr/row 'monday' must be text/ ],
    [ sub { my $d = good(); $d->{rows}{monday} = []; $d },    qr/row 'monday' is an empty list/ ],
    [ sub { my $d = good(); $d->{rows}{monday} = [ 'a', {} ]; $d }, qr/every line must be text/ ],
    [ sub { my $d = good(); $d->{rows}{monday} = { meaning => 'x' }; $d }, qr/row 'monday' needs 'text'/ ],
    [ sub { my $d = good(); $d->{sources} = {}; $d }, qr/'sources' must be a list/ ],
    [ sub { my $d = good(); $d->{sources} = []; $d }, qr/at least one source/ ],
    [ sub { my $d = good(); $d->{sources} = ['x']; $d }, qr/source 1 must be an object/ ],
    [ sub { my $d = good(); $d->{sources} = [ { grade => 'A' } ]; $d }, qr/source 1 needs a 'url' or a 'citation'/ ],
    [ sub { my $d = good(); $d->{sources}[0]{url} = 'ftp://x'; $d }, qr/'url' must start with http/ ],
    [ sub { my $d = good(); $d->{sources}[0]{grade} = 'D'; $d }, qr/'grade' must be A, B or C/ ],
    [ sub { my $d = good(); $d->{verified} = 'yes'; $d }, qr/'verified' must be true or false/ ],
    [ sub { my $d = good(); $d->{variants} = []; $d }, qr/'variants' must be an object/ ],
    [ sub { my $d = good(); $d->{conditions} = {}; $d }, qr/'conditions' must be a list/ ],
);
for my $case (@bad) {
    my ( $make, $want ) = @$case;
    eval { validate_lore( $make->(), 'case.json' ) };
    like( $@, qr/^Lore file case\.json: .*?$want/, "invalid: $want" );
}

eval { validate_lore( good(), 'x.json', 'other' ) };
like( $@, qr/'name' is 'good' but the file is named 'other'/, 'expected name' );
eval { validate_lore( [] ) };
like( $@, qr/^Lore file tradition: /, 'no file name given: the message says "tradition"' );

ok( validate_lore( { %{ good() }, verified => 1 } ), 'verified may be 1' );
ok( validate_lore( { %{ good() }, sources => [ { citation => 'A book, p. 12' } ] } ),
    'a source may be a citation without a url' );

# --- SYNOPSIS of Date::DayOfWeek::DataFile and ::Lore, run against the test files ---
is( read_data_file( find_data_files('Lore')->{test_wedding} )->{name}, 'test_wedding',
    'DataFile SYNOPSIS' );

done_testing();
