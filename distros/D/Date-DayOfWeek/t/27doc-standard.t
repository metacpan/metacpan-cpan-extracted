use strict;
use warnings;
use Test::More;
use File::Spec;
use FindBin;
use Storable qw( dclone );
use lib File::Spec->catdir( $FindBin::Bin, 'data', 'docs', 'lib' );

use Date::DayOfWeek::Lore qw( lore_data validate_lore );
use Date::DayOfWeek::DataFile qw( find_data_files read_data_file );

# Issue #64: the documentation standard. A shipped tradition has a summary,
# an about, examples that lore() really returns, and sources that each say
# their grade, whether they were opened, and what they support.

my $ready = defined &Date::DayOfWeek::Lore::validate_lore_docs;

my $good = read_data_file( find_data_files('Lore')->{test_documented} );

# The error from validate_lore() or validate_lore_docs(), or '' if there is none.
sub why_not {
    my ( $code, $data ) = @_;
    my $ok = eval { $code->( $data, 'test_documented.json', 'test_documented' ); 1 };
    return $ok ? '' : "$@";
}

# --- validate_lore() reads the new keys, and checks their shape ---
{
    is( why_not( \&validate_lore, $good ), '', 'validate_lore accepts the documented test tradition' );

    my %bad = (
        'about is a list'            => [ sub { $_[0]{about} = ['x'] },                   qr/'about' must be text/ ],
        'about is empty'             => [ sub { $_[0]{about} = '  ' },                    qr/'about' must be text/ ],
        'examples is not a list'     => [ sub { $_[0]{examples} = {} },                   qr/'examples' must be a list/ ],
        'an example is not an object' => [ sub { $_[0]{examples}[0] = 'x' },              qr/example 1 must be an object/ ],
        'an example has no date'     => [ sub { delete $_[0]{examples}[1]{date} },        qr/example 2 needs a 'date'/ ],
        'an example date is bad'     => [ sub { $_[0]{examples}[1]{date} = '21/12/2026' }, qr/example 2: 'date' must look like YYYY-MM-DD/ ],
        'an example date is not real' => [ sub { $_[0]{examples}[1]{date} = '2026-02-30' }, qr/example 2: '2026-02-30' is not a real date/ ],
        'an example has no text'     => [ sub { delete $_[0]{examples}[0]{text} },        qr/example 1 needs a 'text'/ ],
        'an example text is a list'  => [ sub { $_[0]{examples}[0]{text} = ['x'] },       qr/example 1: 'text' must be text/ ],
        'an example has odd keys'    => [ sub { $_[0]{examples}[0]{colour} = 'red' },     qr/example 1: unknown key 'colour'/ ],
        'example options not object' => [ sub { $_[0]{examples}[2]{options} = 'f' },      qr/example 3: 'options' must be an object/ ],
        'example variant not text'   => [ sub { $_[0]{examples}[4]{variant} = [] },       qr/example 5: 'variant' must be text/ ],
        'opened is not true or false' => [ sub { $_[0]{sources}[0]{opened} = 'yes' },     qr/source 1: 'opened' must be true or false/ ],
        'note is empty'              => [ sub { $_[0]{sources}[0]{note} = '' },           qr/source 1: 'note' must be text/ ],
        'a variant source opened'    => [ sub { $_[0]{variants}{old}{sources}[0]{opened} = 'maybe' }, qr/variant 'old': source 1: 'opened' must be true or false/ ],
    );
    for my $what ( sort keys %bad ) {
        my ( $change, $message ) = @{ $bad{$what} };
        my $data = dclone($good);
        $change->($data);
        like( why_not( \&validate_lore, $data ), $message, "validate_lore: $what" );
    }

    # opened may be 0 and 1 as well as true and false
    my $data = dclone($good);
    $data->{sources}[0]{opened} = 1;
    $data->{sources}[1]{opened} = 0;
    is( why_not( \&validate_lore, $data ), '', 'opened may be 1 or 0' );

    # A tradition with none of the new keys is still a valid file (test data stays small)
    my $small = dclone($good);
    delete @$small{qw( about examples )};
    is( why_not( \&validate_lore, $small ), '', 'validate_lore does not require about or examples' );
}

# --- validate_lore_docs() enforces the standard ---
{
    my $docs = sub { Date::DayOfWeek::Lore::validate_lore_docs(@_) };

    is( why_not( $docs, $good ), '', 'the documented test tradition meets the standard' );
    ok( eval { Date::DayOfWeek::Lore->can('validate_lore_docs') && 1 }, 'validate_lore_docs exists' );
    ok( ( grep { $_ eq 'validate_lore_docs' } @Date::DayOfWeek::Lore::EXPORT_OK ), 'and can be exported' );

    my %bad = (
        'no summary'       => [ sub { delete $_[0]{summary} },        qr/missing 'summary'/ ],
        'no about'         => [ sub { delete $_[0]{about} },          qr/missing 'about'/ ],
        'no examples'      => [ sub { delete $_[0]{examples} },       qr/missing 'examples'/ ],
        'empty examples'   => [ sub { $_[0]{examples} = [] },         qr/'examples' must have at least one example/ ],
        'no grade'         => [ sub { delete $_[0]{sources}[1]{grade} },  qr/source 2 needs a 'grade'/ ],
        'no opened'        => [ sub { delete $_[0]{sources}[0]{opened} }, qr/source 1 needs 'opened'/ ],
        'no note'          => [ sub { delete $_[0]{sources}[1]{note} },   qr/source 2 needs a 'note'/ ],
        'variant source with no note' => [ sub { delete $_[0]{variants}{old}{sources}[0]{note} },
                                           qr/variant 'old': source 1 needs a 'note'/ ],
        'variant source with no grade' => [ sub { delete $_[0]{variants}{old}{sources}[0]{grade} },
                                           qr/variant 'old': source 1 needs a 'grade'/ ],
        'a wrong example'  => [ sub { $_[0]{examples}[0]{text} = 'Something else' },
                                qr/example 1: lore\(\) gives "Monday's line", not "Something else"/ ],
        'an example on a day with no row' => [ sub { $_[0]{examples}[0]{date} = '2026-12-23' },
                                qr/example 1: the tradition says nothing for 2026-12-23/ ],
        'no example for the old variant' => [ sub { splice @{ $_[0]{examples} }, 4, 1 },
                                qr/variant 'old' needs an example/ ],
        'no example for an option value' => [ sub { splice @{ $_[0]{examples} }, 3, 1 },
                                qr/option value 'm' of 'sex' needs an example/ ],
        'example names a variant that does not exist' => [ sub { $_[0]{examples}[4]{variant} = 'nope' },
                                qr/example 5: .*variant/ ],
        'example option with a bad value' => [ sub { $_[0]{examples}[2]{options}{sex} = 'x' },
                                qr/example 3: .*sex/ ],
        'a variant example text wrong' => [ sub { $_[0]{examples}[4]{text} = 'Mondaye' },
                                qr/example 5: lore\(\) gives "Mondaye's line", not "Mondaye"/ ],
    );
    for my $what ( sort keys %bad ) {
        my ( $change, $message ) = @{ $bad{$what} };
        my $data = dclone($good);
        $change->($data);
        like( why_not( $docs, $data ), $message, "validate_lore_docs: $what" );
        like( why_not( $docs, $data ), qr/^Lore file test_documented\.json: /, "validate_lore_docs: $what: names the file" );
    }

    # Whether the date is checked against lore() is by the weekday, not by the example's say-so
    my $data = dclone($good);
    $data->{examples}[0]{date} = '2026-12-28';    # another Monday
    is( why_not( $docs, $data ), '', 'another Monday gives the same text' );

    # The data is not changed by the check
    my $before = dclone($good);
    eval { $docs->($good) };
    is_deeply( $good, $before, 'validate_lore_docs does not change the data' );
}

# --- Every shipped tradition meets the standard ---
{
    my $dir = File::Spec->catdir( $FindBin::Bin, '..', 'lib', 'Date', 'DayOfWeek', 'Lore' );
    my @shipped = sort map { m{([a-z0-9_]+)\.json$} ? $1 : () } glob( File::Spec->catfile( $dir, '*.json' ) );
    ok( scalar @shipped >= 3, 'there are shipped traditions to check' );
  {
        for my $name (@shipped) {
            my $path = File::Spec->catfile( $dir, "$name.json" );
            my $data = read_data_file($path);
            my $ok   = $ready && eval { Date::DayOfWeek::Lore::validate_lore_docs( $data, "$name.json", $name ); 1 };
            ok( $ok, "$name meets the documentation standard" ) or diag $@ || 'validate_lore_docs is not written yet';
        }
    }
}

# --- a variant may have its own full_text ---
{
  {
        my $data = dclone($good);
        $data->{variants}{old}{full_text} = "Mondaye's line\nTuesdaye's line";
        is( why_not( \&validate_lore, $data ), '', 'validate_lore accepts full_text in a variant' );
        $data->{variants}{old}{full_text} = ['x'];
        like( why_not( \&validate_lore, $data ), qr/variant 'old': 'full_text' must be text/, 'a variant full_text must be text' );
        $data->{variants}{old}{full_text} = '  ';
        like( why_not( \&validate_lore, $data ), qr/variant 'old': 'full_text' must be text/, 'and not blank' );
    }
}

# --- the examples and sources, odd shapes ---
{
    my %bad = (
        'example date is a list'    => [ sub { $_[0]{examples}[0]{date} = ['2026-12-21'] }, qr/example 1: 'date' must look like YYYY-MM-DD/ ],
        'example date is null'      => [ sub { $_[0]{examples}[0]{date} = undef },          qr/example 1: 'date' must look like YYYY-MM-DD/ ],
        'example text is null'      => [ sub { $_[0]{examples}[0]{text} = undef },          qr/example 1: 'text' must be text/ ],
        'example text is blank'     => [ sub { $_[0]{examples}[0]{text} = '  ' },           qr/example 1: 'text' must be text/ ],
        'example variant is null'   => [ sub { $_[0]{examples}[4]{variant} = undef },       qr/example 5: 'variant' must be text/ ],
        'example variant is blank'  => [ sub { $_[0]{examples}[4]{variant} = ' ' },         qr/example 5: 'variant' must be text/ ],
        'source note is null'       => [ sub { $_[0]{sources}[0]{note} = undef },           qr/source 1: 'note' must be text/ ],
        'source opened is null'     => [ sub { $_[0]{sources}[0]{opened} = undef },         qr/source 1: 'opened' must be true or false/ ],
        'source opened is 2'        => [ sub { $_[0]{sources}[0]{opened} = 2 },             qr/source 1: 'opened' must be true or false/ ],
        'source opened is a list'   => [ sub { $_[0]{sources}[0]{opened} = [] },            qr/source 1: 'opened' must be true or false/ ],
        'about is null'             => [ sub { $_[0]{about} = undef },                      qr/'about' must be text/ ],
    );
    for my $what ( sort keys %bad ) {
        my ( $change, $message ) = @{ $bad{$what} };
        my $data = dclone($good);
        $change->($data);
        like( why_not( \&validate_lore, $data ), $message, "validate_lore: $what" );
    }

    my $docs = sub { Date::DayOfWeek::Lore::validate_lore_docs(@_) };

    # a variant needs no sources of its own
    my $data = dclone($good);
    delete $data->{variants}{old}{sources};
    is( why_not( $docs, $data ), '', 'a variant with no sources of its own meets the standard' );

    # a tradition with no variants and no options needs no more examples than one
    my $plain = dclone($good);
    delete @$plain{qw( variants options )};
    $plain->{rows}{friday} = 'Friday text';
    $plain->{examples} = [ { date => '2026-12-21', text => "Monday's line" } ];
    is( why_not( $docs, $plain ), '', 'a tradition with no variants and no options needs one example' );

    # an example with an option the tradition does not have
    $data = dclone($good);
    $data->{examples}[2]{options}{colour} = 'red';
    like( why_not( $docs, $data ), qr/example 3: .*colour/, 'an example with an option the tradition does not have is refused' );

    # an option given without a variant on a tradition whose variants do not use it is still checked
    $data = dclone($good);
    $data->{examples}[4]{options} = { sex => 'x' };
    like( why_not( $docs, $data ), qr/example 5: .*sex/, 'an example option with a bad value on a variant example is refused' );

    # validate_lore_docs checks the structure first
    $data = dclone($good);
    $data->{rows} = 'x';
    like( why_not( $docs, $data ), qr/'rows' must be an object/, 'validate_lore_docs checks the format first' );
    like( why_not( $docs, 'not a hash' ), qr/must be a JSON object/, 'and that it is an object' );

    # called with only the data, the message says 'tradition'
    my $ok = eval { $docs->( do { my $d = dclone($good); delete $d->{about}; $d } ); 1 };
    like( $@, qr/^Lore file tradition: missing 'about'/, 'with no file name the message says "tradition"' );
}

done_testing();
