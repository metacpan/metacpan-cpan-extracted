use strict;
use warnings;
use Test::More;
use File::Spec;
use FindBin;
use lib File::Spec->catdir( $FindBin::Bin, 'data', 'lore54', 'lib' );
use lib File::Spec->catdir( $FindBin::Bin, 'data', 'lore55', 'lib' );

use Date::DayOfWeek ();

# Issue #56: the date object. One date, many questions.
# 18 December 2026 is a Friday; 23 December 2026 is a Wednesday and a wage
# day on the five-day test cycle.

{
    package Fake::Date;
    sub new { my ( $c, @a ) = @_; bless [@a], $c }
    sub day   { $_[0][0] }
    sub month { $_[0][1] }
    sub year  { $_[0][2] }
}

{

    my $day = Date::DayOfWeek->new( 18, 12, 2026 );
    isa_ok( $day, 'Date::DayOfWeek', 'new( d, m, y )' );
    is( $day->day,   18,   'day' );
    is( $day->month, 12,   'month' );
    is( $day->year,  2026, 'year' );
    is( $day->hour,  undef, 'no hour' );
    is( $day->dayofweek, 5,        'dayofweek' );
    is( $day->dayname,   'Friday', 'dayname' );
    is( "$day", '2026-12-18', 'stringifies to YYYY-MM-DD' );
    is( Date::DayOfWeek->new( 1, 1, -44 ) . '', '-0044-01-01', 'a negative year' );
    is( Date::DayOfWeek->new( 5, 3, 7 ) . '',   '0007-03-05', 'a small year' );

    # Other ways to make one
    is( Date::DayOfWeek->new('2026-12-18') . '', '2026-12-18', "new('YYYY-MM-DD')" );
    is( Date::DayOfWeek->new( Fake::Date->new( 18, 12, 2026 ) ) . '', '2026-12-18', 'new( $date_object )' );
    is( Date::DayOfWeek->new($day) . '', '2026-12-18', 'new( $another_day )' );
    my ( $d, $m, $y ) = ( localtime(time) )[ 3, 4, 5 ];
    is( Date::DayOfWeek->new . '', sprintf( '%04d-%02d-%02d', $y + 1900, $m + 1, $d ), 'new() is today' );
    is( Date::DayOfWeek->new( 23, 12, 2026, hour => 20 )->hour, 20, 'new( ..., hour => 20 )' );
    is( Date::DayOfWeek->new( hour => 9 )->hour, 9, 'new( hour => 9 ) is today at 9' );

    # The functions take it too
    is( Date::DayOfWeek::dayofweek($day), 5, 'dayofweek( $day )' );
    is( Date::DayOfWeek::dayname($day), 'Friday', 'dayname( $day )' );

    # Lore
    is( $day->lore('test_rhyme'), 'Friday for losses', '->lore( name )' );
    is( $day->lore( 'test_akan', sex => 'f' ), 'Afua', '->lore( name, option )' );
    is_deeply( [ $day->lore('test_rhyme') ], ['Friday for losses'], '->lore in list context' );
    my $all = $day->lore;
    is( ref $all, 'HASH', '->lore with no name: a hash' );
    is( $all->{test_rhyme}, 'Friday for losses', '... with every tradition for the day' );
    is( $all->{test_market}, 'Wage line', '... on every cycle (18 Dec 2026 is wage)' );
    ok( !exists $all->{test_thirteenth}, '... and none that say nothing' );

    # The hour is remembered for traditions with a split day
    my $wed = Date::DayOfWeek->new( 23, 12, 2026, hour => 20 );
    is( $wed->lore('test_mahabote'), 'Tuskless elephant', 'the object\'s hour is used' );
    is( $wed->lore( 'test_mahabote', hour => 10 ), 'Tusked elephant', 'an hour given to ->lore wins' );
    is( $wed->lore('test_akan'), 'Kwaku / Akua', 'and not passed to traditions without a split' );
    is( $wed->lore->{test_mahabote}, 'Tuskless elephant', '->lore with no name uses the hour too' );
    is( Date::DayOfWeek->new( 23, 12, 2026 )->lore('test_mahabote'), 'Tusked elephant / Tuskless elephant',
        'no hour: both halves' );

    # Cycles
    is( $wed->cycle('weekday'),   'wednesday', '->cycle( weekday )' );
    is( $wed->cycle('test_five'), 'wage',      '->cycle( test_five )' );
    my $cycles = $wed->cycles;
    is( ref $cycles, 'HASH', '->cycles: a hash' );
    is( $cycles->{weekday},   'wednesday', '... with the weekday' );
    is( $cycles->{test_five}, 'wage',      '... and every other cycle' );
    is_deeply( [ sort keys %$cycles ], [ Date::DayOfWeek::cycles() ], '... and nothing else' );

    # Traditions with something to say
    my @t = grep {/^test_/} $wed->traditions;
    is_deeply( \@t, [qw( test_akan test_mahabote test_market test_rhyme test_variants )], '->traditions: sorted, only those with text' );
    ok( !( grep { $_ eq 'test_thirteenth' } $wed->traditions ), '... so no Tuesday the 13th on a Wednesday' );
    ok( ( grep { $_ eq 'test_thirteenth' } Date::DayOfWeek->new( 13, 1, 2026 )->traditions ),
        '... but yes on Tuesday 13 January 2026' );

    # The functions still work as functions
    is( Date::DayOfWeek::lore( 18, 12, 2026, 'test_rhyme' ), 'Friday for losses', 'lore() as a function' );
    ok( ( grep { $_ eq 'test_rhyme' } Date::DayOfWeek::traditions() ), 'traditions() as a function' );
    ok( ( grep { $_ eq 'weekday' } Date::DayOfWeek::cycles() ), 'cycles() as a function: names' );

    # Errors
    eval { Date::DayOfWeek->new( 30, 2, 2001 ) };
    like( $@, qr/^Not a valid date \(day, month, year\): '30', '2', '2001' at \Q$0\E line/, 'new: not a real date' );
    eval { Date::DayOfWeek->new( 1, 2 ) };
    like( $@, qr/^new\(\) takes a day, month and year, a date object, a YYYY-MM-DD date, or nothing for today/,
        'new: two numbers' );
    eval { Date::DayOfWeek->new('2026-13-01') };
    like( $@, qr/^Not a valid date \(day, month, year\): '01', '13', '2026'/, 'new: a bad ISO date' );
    eval { Date::DayOfWeek->new('Friday') };
    like( $@, qr/^new\(\) takes a day/, 'new: a word' );
    eval { Date::DayOfWeek->new( 18, 12, 2026, colour => 'red' ) };
    like( $@, qr/^new\(\) has no option 'colour'\. It takes: hour/, 'new: an unknown option' );
    for my $bad ( 24, -1, 'noon' ) {
        eval { Date::DayOfWeek->new( 18, 12, 2026, hour => $bad ) };
        like( $@, qr/^Hour must be a number from 0 up to 24, not '\Q$bad\E'/, "new: hour $bad" );
    }
    eval { $day->cycle('nope') };
    like( $@, qr/^No cycle named 'nope'/, '->cycle: unknown cycle' );
    eval { $day->cycle };
    like( $@, qr/^A cycle name is needed/, '->cycle with no name' );
    eval { $day->lore('test_rhym') };
    like( $@, qr/^No tradition named 'test_rhym'\. Did you mean 'test_rhyme'\?/, '->lore: unknown name' );
}

done_testing();
