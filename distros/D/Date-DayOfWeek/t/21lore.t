use strict;
use warnings;
use Test::More;
use File::Spec;
use FindBin;
use lib File::Spec->catdir( $FindBin::Bin, 'data', 'lore54', 'lib' );

use Date::DayOfWeek::Lore ();

# Real traditions ship in lib/ from 2.000; these tests look only at the
# test-only ones.
sub only_test { grep {/^test_/} @_ }
sub test_hash { my $h = shift; +{ map { $_ => $h->{$_} } grep {/^test_/} keys %$h } }
use Date::DayOfWeek::Cycle qw(cycle_names);

# Issue #54: lore() and the listing functions. The test-only traditions
# are in t/data/lore54/lib/Date/DayOfWeek/Lore/: test_rhyme (weekday) and
# test_market (on the five-day test cycle).

{
    package Fake::Date;
    sub new { my ( $c, @a ) = @_; bless [@a], $c }
    sub day   { $_[0][0] }
    sub month { $_[0][1] }
    sub year  { $_[0][2] }
}

{
    Date::DayOfWeek::Lore->import(qw( lore lore_row traditions tradition_info lore_values cycles ));

    # --- lore() with a tradition name ---
    is( lore( 23, 12, 2026, 'test_rhyme' ), 'Wednesday the best day of all', 'lore( d, m, y, name )' );
    is( lore( Fake::Date->new( 23, 12, 2026 ), 'test_rhyme' ), 'Wednesday the best day of all',
        'lore( $date_object, name )' );
    is( lore( 21, 12, 2026, 'test_rhyme' ), 'Monday for wealth', 'another day' );
    is( lore( 20, 12, 2026, 'test_rhyme' ), "Sunday's line one, and Sunday's line two.",
        'two lines are joined with a space' );
    is( lore( 19, 12, 2026, 'test_rhyme' ), 'Saturday for no luck at all', 'an object row gives its text' );
    my ( $d, $m, $y ) = ( localtime(time) )[ 3, 4, 5 ];
    is( scalar lore('test_rhyme'), scalar lore( $d, $m + 1, $y + 1900, 'test_rhyme' ), 'lore( name ) is today' );

    # In list context: the text, then the row's other fields
    is_deeply( [ lore_row( 19, 12, 2026, 'test_rhyme' ) ], [ 'Saturday for no luck at all', meaning => 'a bad day' ],
        'lore_row: text and extra fields' );
    is_deeply( [ lore_row( 20, 12, 2026, 'test_rhyme' ) ],
        [ "Sunday's line one, and Sunday's line two.", lines => [ "Sunday's line one,", "and Sunday's line two." ] ],
        'lore_row: two lines as lines' );
    is_deeply( [ lore( 23, 12, 2026, 'test_rhyme' ) ], ['Wednesday the best day of all'], 'lore_row: plain text' );

    # A day the tradition says nothing about
    my $m54 = lore( 7, 5, 2008, 'test_market' );    # kliwon
    is( $m54, undef, 'a day with no row gives undef' );
    is_deeply( [ lore( 7, 5, 2008, 'test_market' ) ], [], 'and an empty list in list context' );

    # Another cycle
    is( lore( 6, 5, 2008, 'test_market' ), 'Wage line', 'lore on the five-day cycle (the anchor day)' );
    is( lore( 11, 5, 2008, 'test_market' ), 'Wage line', 'five days later, the same position' );
    is( lore( 8, 5, 2008, 'test_market' ), 'Legi line', 'legi, two days after wage' );

    # --- lore() with no name: every tradition for the day ---
    is_deeply( test_hash( lore( 24, 12, 2026 ) ), { test_rhyme => 'Thursday for crosses' },
        'lore( d, m, y ): only traditions with something to say (24 Dec 2026 is kliwon)' );
    is_deeply( test_hash( lore( 6, 5, 2008 ) ), { test_rhyme => 'Tuesday for health', test_market => 'Wage line' },
        'lore( d, m, y ): two traditions' );
    is_deeply( lore( Fake::Date->new( 6, 5, 2008 ) ), lore( 6, 5, 2008 ), 'lore( $date_object )' );
    is( ref lore(), 'HASH', 'lore() is every tradition for today' );

    # --- traditions() ---
    is_deeply( [ only_test( traditions() ) ], [qw( test_market test_rhyme )], 'traditions(): sorted names' );
    is_deeply( [ only_test( traditions( cycle => 'weekday' ) ) ],   ['test_rhyme'],  'traditions( cycle => weekday )' );
    is_deeply( [ only_test( traditions( cycle => 'test_five' ) ) ], ['test_market'], 'traditions( cycle => test_five )' );
    is_deeply( [ only_test( traditions( region => qr/java/i ) ) ],  ['test_market'], 'traditions( region => qr// )' );
    is_deeply( [ only_test( traditions( region => 'England' ) ) ],  ['test_rhyme'],  'traditions( region => exact )' );
    is_deeply( [ only_test( traditions( verified => 1 ) ) ],        ['test_rhyme'],  'traditions( verified => 1 )' );
    is_deeply( [ only_test( traditions( verified => 0 ) ) ],        ['test_market'], 'traditions( verified => 0 )' );
    is_deeply( [ only_test( traditions( region => 'England', cycle => 'test_five' ) ) ], [], 'two filters, no match' );
    is_deeply( [ only_test( traditions( era => qr/1906/ ) ) ], ['test_rhyme'], 'a field only one tradition has' );

    # --- tradition_info() ---
    my $info = tradition_info('test_rhyme');
    is( $info->{name},     'test_rhyme',       'tradition_info: name' );
    is( $info->{title},    'Wedding days, with a Sabbath line (test)', 'tradition_info: title' );
    is( $info->{region},   'England',          'tradition_info: region' );
    is( $info->{era},      'in print by 1906', 'tradition_info: era' );
    is( $info->{cycle},    'weekday',          'tradition_info: cycle defaults to weekday' );
    is( $info->{verified}, 1,                  'tradition_info: verified' );
    is( $info->{sources}[0]{grade}, 'B',       'tradition_info: sources' );
    is_deeply( $info->{options},  {}, 'tradition_info: no options' );
    is_deeply( $info->{variants}, [], 'tradition_info: no variants' );
    is_deeply( $info->{splits},   {}, 'tradition_info: no splits' );
    ok( !exists $info->{rows}, 'tradition_info has no rows (use lore_values)' );
    is( tradition_info('test_market')->{cycle},    'test_five', 'tradition_info: another cycle' );
    is( tradition_info('test_market')->{verified}, 0,           'tradition_info: verified false' );
    $info->{title} = 'changed';
    is( tradition_info('test_rhyme')->{title}, 'Wedding days, with a Sabbath line (test)', 'tradition_info is a copy' );

    # --- lore_values() ---
    is_deeply(
        [ lore_values('test_rhyme') ],
        [
            sunday    => "Sunday's line one, and Sunday's line two.",
            monday    => 'Monday for wealth',
            tuesday   => 'Tuesday for health',
            wednesday => 'Wednesday the best day of all',
            thursday  => 'Thursday for crosses',
            friday    => 'Friday for losses',
            saturday  => 'Saturday for no luck at all',
        ],
        'lore_values: position => text, in cycle order'
    );
    is_deeply( [ lore_values('test_market') ], [ legi => 'Legi line', wage => 'Wage line' ],
        'lore_values: cycle order, days without rows left out' );

    # --- cycles() ---
    is_deeply( [ cycles() ], [ cycle_names() ], 'cycles() is cycle_names()' );
    ok( ( grep { $_ eq 'test_five' } cycles() ), 'cycles() includes the test cycle' );

    # --- From Date::DayOfWeek too ---
    my $ok = eval q{
        package Re::Export;
        use Date::DayOfWeek qw( lore traditions tradition_info lore_values cycles );
        lore( 23, 12, 2026, 'test_rhyme' ) eq 'Wednesday the best day of all'
            && ( grep {/^test_/} traditions() )[0] eq 'test_market'
            && tradition_info('test_rhyme')->{region} eq 'England'
            && scalar( () = lore_values('test_rhyme') ) == 14
            && ( grep { $_ eq 'weekday' } cycles() );
    };
    ok( $ok, 'Date::DayOfWeek exports all five on request' ) or diag $@;

    # --- Errors ---
    eval { lore( 23, 12, 2026, 'test_rhym' ) };
    like( $@, qr/^No tradition named 'test_rhym'\. Did you mean 'test_rhyme'\? at \Q$0\E line/,
        'a near miss suggests the closest name, and names the caller' );
    eval { lore( 23, 12, 2026, 'zzzzzzzzzzzz' ) };
    like( $@, qr/^No tradition named 'zzzzzzzzzzzz'\. Known: (?:.*, )?test_market, test_rhyme(?:, .*)? at /, 'no near miss: the list' );
    eval { tradition_info('test_rhym') };
    like( $@, qr/^No tradition named 'test_rhym'\. Did you mean 'test_rhyme'\?/, 'tradition_info: unknown name' );
    eval { lore_values('nope') };
    like( $@, qr/^No tradition named 'nope'/, 'lore_values: unknown name' );
    eval { tradition_info() };
    like( $@, qr/^tradition_info\(\) needs a tradition name/, 'tradition_info with no name' );
    eval { lore_values() };
    like( $@, qr/^lore_values\(\) needs a tradition name/, 'lore_values with no name' );
    eval { lore( 23, 12, 2026, 'Test Rhyme' ) };
    like( $@, qr/^Tradition names are lower-case letters, digits and underscores, not 'Test Rhyme'/, 'a bad name' );

    eval { lore( 30, 2, 2001, 'test_rhyme' ) };
    like( $@, qr/^Not a valid date \(day, month, year\): '30', '2', '2001' at /, 'lore: not a real date' );
    eval { lore( 1, 2, 'test_rhyme' ) };
    like( $@, qr/^lore\(\) takes a day, month and year, or a date object, or nothing for today, then a tradition name/,
        'lore: two numbers and a name' );
    eval { lore( bless( {}, 'No::Methods' ), 'test_rhyme' ) };
    like( $@, qr/^Cannot get a date from No::Methods/, 'lore: an object without date methods' );
    eval { lore( 23, 12, 2026, 'test_rhyme', 'odd' ) };
    like( $@, qr/^lore\(\) options come in name => value pairs/, 'lore: an odd option list' );
    eval { lore( 23, 12, 2026, sex => 'f' ) };
    like( $@, qr/^lore\(\) options need a tradition name/, 'lore: options without a name' );

    eval { traditions('odd') };
    like( $@, qr/^traditions\(\) takes field => value pairs/, 'traditions: odd arguments' );
    eval { traditions( colour => 'green' ) };
    like( $@, qr/^traditions\(\) cannot filter on 'colour'/, 'traditions: unknown field' );
}

done_testing();
