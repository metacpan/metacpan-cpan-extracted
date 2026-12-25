use strict;
use warnings;
use Test::More;
use File::Spec;
use FindBin;
use lib File::Spec->catdir( $FindBin::Bin, 'data', 'lore55', 'lib' );

use Date::DayOfWeek::Lore qw(validate_lore);

# Real traditions ship in lib/ from 2.000; these tests look only at the
# test-only ones.
sub only_test { grep {/^test_/} @_ }
sub test_hash { my $h = shift; +{ map { $_ => $h->{$_} } grep {/^test_/} keys %$h } }

# Issue #55: extra inputs. Test-only traditions in
# t/data/lore55/lib/Date/DayOfWeek/Lore/:
#   test_akan        option sex (m, f), with an extra field
#   test_twins       two options, one inside the other
#   test_mahabote    Wednesday split at 18:00
#   test_thirteenth  date conditions only (Tuesday the 13th ...)
#   test_weather     rows, plus nth-weekday and day-and-month conditions
#   test_variants    a second wording
#
# Dates used: 18 Dec 2026 Friday, 23 Dec 2026 Wednesday, 24 Dec 2026
# Thursday, 25 Dec 2026 the last Friday, 6 Dec 2026 the first Sunday,
# 13 Dec 2026 the second Sunday, 21 Dec 2026 Monday, 13 Jan 2026 Tuesday,
# 20 Jan 2026 Tuesday, 13 Feb 2026 Friday, 17 Apr 2026 Friday.

{
    Date::DayOfWeek::Lore->import(qw( lore lore_row tradition_info lore_values traditions ));

    # All six load and validate
    is_deeply( [ only_test( traditions() ) ],
        [qw( test_akan test_mahabote test_thirteenth test_twins test_variants test_weather )],
        'every extra-input test file loads' );

    # --- An option: sex ---
    is( lore( 18, 12, 2026, 'test_akan', sex => 'f' ), 'Afua', 'sex => f' );
    is( lore( 18, 12, 2026, 'test_akan', sex => 'm' ), 'Kofi', 'sex => m' );
    is( lore( 18, 12, 2026, 'test_akan' ), 'Kofi / Afua', 'no sex: both, in the declared order' );
    is_deeply( [ lore_row( 18, 12, 2026, 'test_akan', sex => 'f' ) ], [ 'Afua', meaning => 'fertility' ],
        'lore_row: the chosen text and the extra field' );
    is_deeply( [ lore_row( 18, 12, 2026, 'test_akan' ) ],
        [ 'Kofi / Afua', m => 'Kofi', f => 'Afua', meaning => 'fertility' ],
        'lore_row without the option: each choice, then the extra field' );
    is_deeply( tradition_info('test_akan')->{options}, { sex => [ 'm', 'f' ] }, 'tradition_info: options' );
    is_deeply( [ lore_values( 'test_akan', sex => 'f' ) ],
        [ sunday => 'Akosua', monday => 'Adwoa', tuesday => 'Abena', wednesday => 'Akua',
          thursday => 'Yaa', friday => 'Afua', saturday => 'Ama' ],
        'lore_values with an option' );
    is( { lore_values('test_akan') }->{friday}, 'Kofi / Afua', 'lore_values without the option' );

    # --- Two options, one inside the other ---
    is( lore( 18, 12, 2026, 'test_twins', twin => 'elder', sex => 'f' ), 'Elder girl', 'two options' );
    is( lore( 18, 12, 2026, 'test_twins', sex => 'f', twin => 'younger' ), 'Younger girl', 'in any order' );
    is( lore( 18, 12, 2026, 'test_twins', twin => 'elder' ), 'Elder boy / Elder girl', 'only the outer option' );
    is( lore( 18, 12, 2026, 'test_twins', sex => 'm' ), 'Elder boy / Younger boy', 'only the inner option' );
    is( lore( 18, 12, 2026, 'test_twins' ), 'Elder boy / Elder girl / Younger boy / Younger girl', 'neither' );
    is( lore( 17, 12, 2026, 'test_twins', twin => 'elder' ), undef, 'a day with no row, with options' );

    # --- Hour split ---
    is( lore( 23, 12, 2026, 'test_mahabote', hour => 10 ),    'Tusked elephant',   'Wednesday before 18:00' );
    is( lore( 23, 12, 2026, 'test_mahabote', hour => 20 ),    'Tuskless elephant', 'Wednesday after 18:00' );
    is( lore( 23, 12, 2026, 'test_mahabote', hour => 18 ),    'Tuskless elephant', '18:00 itself is after' );
    is( lore( 23, 12, 2026, 'test_mahabote', hour => 17.99 ), 'Tusked elephant',   '17.99 is before' );
    is( lore( 23, 12, 2026, 'test_mahabote', hour => 0 ),     'Tusked elephant',   'midnight is before' );
    is( lore( 23, 12, 2026, 'test_mahabote' ), 'Tusked elephant / Tuskless elephant', 'no hour: both' );
    is_deeply( [ lore_row( 23, 12, 2026, 'test_mahabote' ) ],
        [ 'Tusked elephant / Tuskless elephant', wednesday_day => 'Tusked elephant', wednesday_night => 'Tuskless elephant' ],
        'lore_row without the hour: both, by name' );
    is_deeply( [ lore_row( 23, 12, 2026, 'test_mahabote', hour => 20 ) ], [ 'Tuskless elephant', planet => 'Rahu' ],
        'lore_row with the hour: the extra field' );
    is( lore( 24, 12, 2026, 'test_mahabote', hour => 20 ), 'Rat', 'the hour does not change other days' );
    is_deeply( tradition_info('test_mahabote')->{splits},
        { wednesday => { hour => 18, before => 'wednesday_day', after => 'wednesday_night' } }, 'tradition_info: splits' );
    is_deeply( [ map { $_ } ( lore_values('test_mahabote') )[ map { $_ * 2 } 0 .. 7 ] ],
        [qw( sunday monday tuesday wednesday_day wednesday_night thursday friday saturday )],
        'lore_values: the split days in place of wednesday' );

    # --- Date conditions ---
    is( lore( 13, 1, 2026, 'test_thirteenth' ), 'Tuesday the 13th: neither marry nor set sail.', 'Tuesday the 13th' );
    is( lore( 13, 2, 2026, 'test_thirteenth' ), 'Friday the 13th.', 'Friday the 13th' );
    is( lore( 17, 4, 2026, 'test_thirteenth' ), 'Friday the 17th.', 'Friday the 17th' );
    is_deeply( [ lore_row( 17, 4, 2026, 'test_thirteenth' ) ], [ 'Friday the 17th.', where => 'Italy' ],
        'a condition\'s extra field' );
    is( lore( 14, 1, 2026, 'test_thirteenth' ), undef, 'Wednesday the 14th: nothing' );
    is( lore( 20, 1, 2026, 'test_thirteenth' ), undef, 'Tuesday the 20th: nothing' );
    is_deeply( lore( 13, 1, 2026 )->{test_thirteenth}, 'Tuesday the 13th: neither marry nor set sail.',
        'conditions in lore( d, m, y )' );
    ok( !exists lore( 14, 1, 2026 )->{test_thirteenth}, 'and absent on other days' );

    # nth weekday of the month, and a condition beats the row
    is( lore( 25, 12, 2026, 'test_weather' ), 'Last Friday of the month.', 'nth -1: the last Friday' );
    is( lore( 18, 12, 2026, 'test_weather' ), 'Friday row.',               'not the last Friday: the row' );
    is( lore( 6,  12, 2026, 'test_weather' ), 'First Sunday of the month.', 'nth 1: the first Sunday' );
    is( lore( 13, 12, 2026, 'test_weather' ), 'Sunday row.',               'the second Sunday: the row' );
    is( lore( 21, 12, 2026, 'test_weather' ), 'Monday 21 December.',       'day and month' );
    is( lore( 28, 12, 2026, 'test_weather' ), undef,                       'another Monday: nothing' );
    is( lore( 31, 12, 2027, 'test_weather' ), 'Last Friday of the month.', 'the 31st can be the last Friday' );
    is( lore( 30, 4, 2027,  'test_weather' ), 'Last Friday of the month.', 'so can the 30th of a 30-day month' );
    is( lore( 26, 2, 2027,  'test_weather' ), 'Last Friday of the month.', 'and 26 February' );
    is( lore( 22, 2, 2030,  'test_weather' ), 'Last Friday of the month.', '22 February 2030: 28 days, so the last' );
    is( lore( 22, 2, 2029,  'test_weather' ), undef, '22 February 2029 is a Thursday' );

    # --- Variants ---
    is( lore( 21, 12, 2026, 'test_variants' ), 'Monday for wealth', 'the default wording' );
    is( lore( 21, 12, 2026, 'test_variants', variant => 'baltimore' ), 'Married on Monday, married for wealth',
        'variant => baltimore' );
    is( lore( 18, 12, 2026, 'test_variants', variant => 'baltimore' ), 'Married on Friday, married for losses',
        'a day only the variant has' );
    is( lore( 18, 12, 2026, 'test_variants' ), undef, 'the default has no Friday' );
    is_deeply( tradition_info('test_variants')->{variants}, ['baltimore'], 'tradition_info: variants' );
    is_deeply( [ lore_values( 'test_variants', variant => 'baltimore' ) ],
        [ monday => 'Married on Monday, married for wealth', wednesday => 'Married on Wednesday, the best day of all',
          friday => 'Married on Friday, married for losses' ], 'lore_values with a variant' );

    # --- Errors in lore() ---
    eval { lore( 18, 12, 2026, 'test_akan', sex => 'x' ) };
    like( $@, qr/^Option 'sex' of 'test_akan' must be one of m, f, not 'x' at \Q$0\E line/, 'a value outside the list' );
    eval { lore( 18, 12, 2026, 'test_akan', colour => 'red' ) };
    like( $@, qr/^Tradition 'test_akan' has no option 'colour'\. It has: sex at /, 'an option it does not have' );
    eval { lore( 18, 12, 2026, 'test_variants', sex => 'f' ) };
    like( $@, qr/^Tradition 'test_variants' has no option 'sex'\. It has: variant at /, 'listing what it does have' );
    eval { lore( 18, 12, 2026, 'test_variants', variant => 'boston' ) };
    like( $@, qr/^Tradition 'test_variants' has no variant 'boston'\. It has: baltimore at /, 'an unknown variant' );
    eval { lore( 18, 12, 2026, 'test_akan', variant => 'x' ) };
    like( $@, qr/^Tradition 'test_akan' has no option 'variant'\. It has: sex at /, 'variant where there are none' );
    eval { lore( 23, 12, 2026, 'test_akan', hour => 20 ) };
    like( $@, qr/^Tradition 'test_akan' has no option 'hour'\. It has: sex at /, 'hour where nothing is split' );
    for my $bad ( 24, -1, 'noon', '', undef ) {
        my $show = defined $bad ? "'$bad'" : 'undef';
        eval { lore( 23, 12, 2026, 'test_mahabote', hour => $bad ) };
        like( $@, qr/^Hour must be a number from 0 up to 24, not \Q$show\E at /, "hour $show" );
    }
    eval { lore_values( 'test_akan', sex => 'x' ) };
    like( $@, qr/^Option 'sex' of 'test_akan' must be one of m, f, not 'x'/, 'lore_values checks options too' );

    # --- The validator ---
    my $base = sub {
        +{ name => 'v', title => 'V', rows => { monday => 'M' }, sources => [ { citation => 'c' } ], @_ };
    };
    my @bad = (
        [ { options => { sex => 'm' } },               qr/option 'sex' must be a list of values/ ],
        [ { options => { sex => [] } },                qr/option 'sex' must be a list of values/ ],
        [ { options => { sex => [ 'm', 'm' ] } },      qr/option 'sex' has 'm' twice/ ],
        [ { options => { sex => [ 'm', '' ] } },       qr/option 'sex': every value must be text/ ],
        [ { options => { Sex => ['m'] } },             qr/option names are lower-case letters, digits and underscores, not 'Sex'/ ],
        [ { options => { hour => ['1'] } },            qr/'hour' is not an option name: use 'splits'/ ],
        [ { options => { variant => ['x'] } },         qr/'variant' is not an option name: use 'variants'/ ],
        [ { options => { a => [ 'x', 'y' ], b => [ 'x', 'z' ] } }, qr/value 'x' is in options 'a' and 'b'/ ],
        [ { rows => { monday => { m => 'K' } } },      qr/row 'monday' needs 'text' or values of an option/ ],
        [ { options => { sex => [ 'm', 'f' ] }, rows => { monday => { m => 'K', f => '' } } }, qr/row 'monday' 'f' must be text/ ],
        [ { options => { a => ['x'], b => ['y'] }, rows => { monday => { x => 'X', y => 'Y' } } },
            qr/row 'monday' mixes values of options 'a' and 'b'/ ],
        [ { splits => { funday => { hour => 18, before => 'a', after => 'b' } } }, qr/split 'funday' is not a position/ ],
        [ { splits => { monday => { hour => 25, before => 'a', after => 'b' } } }, qr/split 'monday': 'hour' must be a number from 0 up to 24/ ],
        [ { splits => { monday => { hour => 6, before => 'a' } } }, qr/split 'monday' needs 'hour', 'before' and 'after'/ ],
        [ { splits => { monday => { hour => 6, before => 'a', after => 'a' } } }, qr/split 'monday': 'before' and 'after' must differ/ ],
        [ { splits => { monday => { hour => 6, before => 'tuesday', after => 'b' } } }, qr/split 'monday': 'tuesday' is already a position/ ],
        [ { splits => { monday => { hour => 6, before => 'a', after => 'b', x => 1 } } }, qr/split 'monday': unknown key 'x'/ ],
        [ { splits => { monday => { hour => 6, before => 'a', after => 'b' } } }, qr/row 'monday' is split: use 'a' and 'b'/ ],
        [ { conditions => [ 'x' ] },                   qr/condition 1 must be an object/ ],
        [ { conditions => [ { day => 13, text => 'x' } ] }, qr/condition 1 needs 'weekday'/ ],
        [ { conditions => [ { weekday => 'funday', day => 13, text => 'x' } ] }, qr/condition 1: 'funday' is not a weekday/ ],
        [ { conditions => [ { weekday => 'friday', day => 13 } ] }, qr/condition 1 needs 'text'/ ],
        [ { conditions => [ { weekday => 'friday', text => 'x' } ] }, qr/condition 1 needs 'day', 'month' or 'nth'/ ],
        [ { conditions => [ { weekday => 'friday', day => 32, text => 'x' } ] }, qr/condition 1: 'day' must be a whole number from 1 to 31/ ],
        [ { conditions => [ { weekday => 'friday', month => 13, day => 1, text => 'x' } ] }, qr/condition 1: 'month' must be a whole number from 1 to 12/ ],
        [ { conditions => [ { weekday => 'friday', nth => 0, text => 'x' } ] }, qr/condition 1: 'nth' must be 1 to 5, or -1 to -5 counting from the end/ ],
        [ { conditions => [ { weekday => 'friday', nth => 6, text => 'x' } ] }, qr/condition 1: 'nth' must be 1 to 5/ ],
        [ { conditions => [ { weekday => 'friday', day => 13, nth => 2, text => 'x' } ] }, qr/condition 1: 'day' and 'nth' cannot both be given/ ],
        [ { cycle => 'test_five', conditions => [ { weekday => 'friday', day => 13, text => 'x' } ] }, qr/unknown cycle 'test_five'|conditions only work on the weekday cycle/ ],
        [ { rows => {}, conditions => [] },            qr/'rows' is empty/ ],
        [ { variants => { b => {} } },                 qr/variant 'b' needs 'rows'/ ],
        [ { variants => { b => { rows => { funday => 'x' } } } }, qr/variant 'b': row 'funday' is not a position/ ],
        [ { variants => { b => { rows => { monday => 'x' }, colour => 1 } } }, qr/variant 'b': unknown key 'colour'/ ],
        [ { variants => { B => { rows => { monday => 'x' } } } }, qr/variant names are lower-case letters, digits and underscores, not 'B'/ ],
        [ { variants => { b => { rows => { monday => 'x' }, sources => [ {} ] } } }, qr/variant 'b': source 1 needs a 'url' or a 'citation'/ ],
    );
    for my $case (@bad) {
        my ( $extra, $want ) = @$case;
        my $data = $base->(%$extra);
        eval { validate_lore( $data, 'test.json' ) };
        like( $@, $want, "validator: $want" );
    }

    # The good shapes pass
    my @good = (
        { options => { sex => [ 'm', 'f' ] }, rows => { monday => { m => 'K', f => 'A', meaning => 'peace' } } },
        { options => { sex => [ 'm', 'f' ] }, rows => { monday => { m => [ 'line 1', 'line 2' ], f => { text => 'A', note => 'n' } } } },
        { rows => {}, conditions => [ { weekday => 'tuesday', day => 13, text => 'x' } ] },
        { conditions => [ { weekday => 'friday', nth => -1, text => [ 'a', 'b' ], note => 'n' } ] },
        { splits => { monday => { hour => 6.5, before => 'monday_early', after => 'monday_late' } },
          rows => { monday_early => 'E', monday_late => 'L' } },
        { variants => { b => { title => 'B', rows => { monday => 'x' }, sources => [ { citation => 'c' } ], notes => 'n' } } },
    );
    for my $extra (@good) {
        my $data = $base->(%$extra);
        ok( eval { validate_lore( $data, 'test.json' ) }, 'validator accepts ' . join( ', ', sort keys %$extra ) )
            or diag $@;
    }
}

done_testing();
