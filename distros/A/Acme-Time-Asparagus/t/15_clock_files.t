use strict;
use warnings;
use Test::More;
use File::Spec;
use File::Temp qw(tempdir);

# Every clock is a JSON file in lib/Acme/Time/Clock. Each one must load,
# and a broken file must be turned away with a message that says why.

use Acme::Time::Clock ();

# How many hours a clock has, or 0 if it is not a clock.
sub nhours { my $h = eval { $_[0]->hours }; return ref $h ? scalar @$h : 0 }

open( my $mf, '<', 'MANIFEST' ) or die "MANIFEST: $!";
my %manifest = map { /^(\S+)/ ? ( $1 => 1 ) : () } <$mf>;
close $mf;

{

    my @files = glob('lib/Acme/Time/Clock/*.json');
    is( scalar @files, 5, 'five clock files' );
    for my $file (@files) {
        my ($name) = $file =~ m{([^/]+)\.json$};
        my $clock = eval { Acme::Time::Clock->from_file($file) };
        ok( $clock, "$file loads" ) or diag $@;
        is( eval { $clock->name }, $name, "$file is named $name" );
        is( nhours($clock), 12, "$file has twelve hours" );
        ok( $manifest{$file}, "$file is in MANIFEST" );
    }

    is_deeply( [ eval { Acme::Time::Clock->list } ],
        [qw(asparagus aubergine dimsum donut sushi)],
        'list() names every clock, sorted' );
}

# Bad files. Each one is written to a scratch directory and read back.
my $dir = tempdir( CLEANUP => 1 );

sub bad_file {
    my ( $name, $text ) = @_;
    my $path = File::Spec->catfile( $dir, "$name.json" );
    open( my $fh, '>:raw', $path ) or die "$path: $!";
    print $fh $text;
    close $fh;
    return $path;
}

my @twelve = map {"\"Hour $_\""} 1 .. 12;
sub hours { return '[' . join( ',', @_ ) . ']' }
my $good_hours = hours(@twelve);

sub clock_json {
    my %f = (
        name     => '"bad"',
        title    => '"A Bad Clock"',
        function => '"badtime"',
        hours    => $good_hours,
        @_,
    );
    return '{' . join( ',', map {"\"$_\":$f{$_}"} grep { defined $f{$_} } sort keys %f ) . '}';
}

my @bad = (
    [ 'not JSON',          'this is not json',                  qr/is not valid JSON/ ],
    [ 'a list',            '[1,2,3]',                           qr/must hold a JSON object/ ],
    [ 'null',              'null',                              qr/must hold a JSON object/ ],
    [ 'empty file',        '',                                  qr/is not valid JSON/ ],
    [ 'title null',        clock_json( title => 'null' ),       qr/'title' must be text/ ],
    [ 'title blank',       clock_json( title => '"  "' ),       qr/'title' must be text/ ],
    [ 'hour null',         clock_json( hours => hours( 'null', @twelve[ 1 .. 11 ] ) ), qr/hour 1 must be text/ ],
    [ 'wrong name',        clock_json( name => '"other"' ),     qr/name 'other' does not match the file name 'bad'/ ],
    [ 'no name',           clock_json( name => undef ),         qr/'name' is missing/ ],
    [ 'no title',          clock_json( title => undef ),        qr/'title' is missing/ ],
    [ 'title not text',    clock_json( title => '[1]' ),        qr/'title' must be text/ ],
    [ 'no function',       clock_json( function => undef ),     qr/'function' is missing/ ],
    [ 'bad function',      clock_json( function => '"bad time"' ), qr/'function' must be a Perl name, not 'bad time'/ ],
    [ 'no hours',          clock_json( hours => undef ),        qr/'hours' is missing/ ],
    [ 'hours not a list',  clock_json( hours => '"Noon"' ),     qr/'hours' must be a list of twelve names/ ],
    [ 'eleven hours',      clock_json( hours => hours( @twelve[ 0 .. 10 ] ) ), qr/'hours' must be a list of twelve names, not 11/ ],
    [ 'thirteen hours',    clock_json( hours => hours( @twelve, '"Extra"' ) ), qr/not 13/ ],
    [ 'empty hour',        clock_json( hours => hours( '""', @twelve[ 1 .. 11 ] ) ), qr/hour 1 is empty/ ],
    [ 'blank hour',        clock_json( hours => hours( '"  "', @twelve[ 1 .. 11 ] ) ), qr/hour 1 is empty/ ],
    [ 'hour not text',     clock_json( hours => hours( '[1]', @twelve[ 1 .. 11 ] ) ), qr/hour 1 must be text/ ],
    [ 'same hour twice',   clock_json( hours => hours( '"Ebi"', '"EBI"', @twelve[ 2 .. 11 ] ) ), qr/'EBI' is on the clock twice/ ],
    [ 'past in an hour',   clock_json( hours => hours( '"Half past"', @twelve[ 1 .. 11 ] ) ), qr/hour 'Half past' has the word 'past' in it/ ],
    [ 'before in an hour', clock_json( hours => hours( '"Before Dawn"', @twelve[ 1 .. 11 ] ) ), qr/hour 'Before Dawn' has the word 'before' in it/ ],
    [ 'two spaces',        clock_json( hours => hours( '"Long  John"', @twelve[ 1 .. 11 ] ) ), qr/hour 'Long  John' has spaces at the ends or two in a row/ ],
    [ 'space at the end',  clock_json( hours => hours( '"Cruller "', @twelve[ 1 .. 11 ] ) ), qr/hour 'Cruller ' has spaces/ ],
    [ 'unknown key',       clock_json( colour => '"red"' ),     qr/unknown key 'colour'/ ],
    [ 'url not text',      clock_json( url => '{}' ),           qr/'url' must be text/ ],
);

{

    for my $case (@bad) {
        my ( $what, $text, $message ) = @$case;
        my $path = bad_file( 'bad', $text );
        my $ok = eval { Acme::Time::Clock->from_file($path); 1 };
        ok( !$ok, "$what: refused" );
        like( $@, $message, "$what: says why" );
        like( $@, qr/\Q$path\E/, "$what: names the file" );
    }

    # Words that only contain 'past' or 'before' are fine.
    my $path = bad_file( 'bad', clock_json( hours => hours( '"Pasta"', '"Beforehand"', @twelve[ 2 .. 11 ] ) ) );
    ok( eval { Acme::Time::Clock->from_file($path); 1 }, 'Pasta and Beforehand are allowed' ) or diag $@;

    # Optional text keys are kept.
    $path = bad_file( 'bad', clock_json( description => '"Bad."', url => '"https://example.com/"' ) );
    my $clock = eval { Acme::Time::Clock->from_file($path) };
    is( eval { $clock->description }, 'Bad.',                 'description is kept' );
    is( eval { $clock->url },         'https://example.com/', 'url is kept' );

    ok( !eval { Acme::Time::Clock->from_file( File::Spec->catfile( $dir, 'nothing.json' ) ); 1 },
        'a missing file croaks' );
    like( $@, qr/Cannot read clock file/, 'and says so' );
    ok( !eval { Acme::Time::Clock->from_file(); 1 }, 'no file name croaks' );
    like( $@, qr/from_file\(\) needs a file name/, 'and says so' );
}

done_testing();
