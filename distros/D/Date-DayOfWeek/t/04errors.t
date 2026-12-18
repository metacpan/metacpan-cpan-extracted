use strict;
use warnings;
use Test::More;

use Date::Doomsday;
use Date::DayOfWeek qw( dayofweek valid_date days_in_month is_leap );
use Date::DayOfWeek::Birthday;
use Date::DayOfWeek::Nails;
use Date::DayOfWeek::Sneeze;

my @warnings;
local $SIG{__WARN__} = sub { push @warnings, @_ };

# doomsday
eval { doomsday('abc') };
like( $@, qr/Year must be an integer, not 'abc'/, 'doomsday: word' );
eval { doomsday(1999.5) };
like( $@, qr/Year must be an integer/, 'doomsday: fraction' );
eval { doomsday(undef) };
like( $@, qr/Year must be an integer, not undef/, 'doomsday: explicit undef' );
eval { doomsday('') };
like( $@, qr/Year must be an integer/, 'doomsday: empty string' );
eval { doomsday( 1999, 2000 ) };
like( $@, qr/at most one argument/, 'doomsday: two arguments' );

# dayofweek
eval { dayofweek( 1, 13, 2001 ) };
like( $@, qr/Month must be an integer from 1 to 12, not '13'/, 'month 13' );
eval { dayofweek( 1, 0, 2001 ) };
like( $@, qr/Month must be an integer from 1 to 12, not '0'/, 'month 0' );
eval { dayofweek( 1, 'Jan', 2001 ) };
like( $@, qr/Month must be/, 'month name' );
eval { dayofweek( 1, 1.5, 2001 ) };
like( $@, qr/Month must be/, 'fractional month' );
eval { dayofweek( 'x', 1, 2001 ) };
like( $@, qr/Day must be a number, not 'x'/, 'day letter' );
eval { dayofweek( undef, 1, 2001 ) };
like( $@, qr/Day must be a number, not undef/, 'day undef' );
eval { dayofweek( 1, 1, 'MMI' ) };
like( $@, qr/Year must be an integer, not 'MMI'/, 'year roman numerals' );
eval { dayofweek( 1, 1 ) };
like( $@, qr/takes three arguments/, 'two arguments' );
eval { dayofweek() };
like( $@, qr/takes three arguments/, 'no arguments' );
eval { dayofweek( 1, 1, 2001, 4 ) };
like( $@, qr/takes three arguments/, 'four arguments' );
eval { dayofweek( 'Inf', 1, 2001 ) };
like( $@, qr/Day must be a number/, 'infinite day' );
eval { dayofweek( 'NaN', 1, 2001 ) };
like( $@, qr/Day must be a number/, 'NaN day' );

# the error is reported at the caller's line, not inside the module
eval { dayofweek( 1, 13, 2001 ) };
like( $@, qr/ at \S*04errors\.t line \d+/, 'croak reports the caller' );

# The rhyme modules
for my $pair ( [ birthday => \&birthday ], [ nails => \&nails ],
    [ sneeze => \&sneeze ] ) {
    my ( $name, $code ) = @$pair;
    eval { $code->( 30, 2, 2001 ) };
    like( $@, qr/Not a valid date/, "$name: February 30" );
    eval { $code->( 29, 2, 1900 ) };
    like( $@, qr/Not a valid date/, "$name: February 29, 1900 (not a leap year)" );
    eval { $code->( 1, 1 ) };
    like( $@, qr/takes a day, month and year/, "$name: two arguments" );
    eval { $code->( 0, 1, 2001 ) };
    like( $@, qr/Not a valid date/, "$name: day 0" );
    eval { $code->( 1, 1, 'x' ) };
    like( $@, qr/Not a valid date/, "$name: year x" );
    eval { $code->(undef) };
    like( $@, qr/takes a day, month and year/, "$name: undef" );
    my $today = eval { $code->() };
    is( $@, '', "$name: no arguments is today and does not die" );
    ok( defined $today && length $today, "$name: today has an answer" );
}

# valid_date, days_in_month, is_leap
ok( valid_date( 29, 2, 2000 ),  'valid_date 29 Feb 2000' );
ok( !valid_date( 29, 2, 1900 ), 'valid_date 29 Feb 1900' );
ok( !valid_date( 31, 4, 2001 ), 'valid_date 31 Apr' );
ok( !valid_date( 1, 1 ),        'valid_date wrong count' );
ok( !valid_date( 1, 1, undef ), 'valid_date undef' );
ok( !valid_date( 1.5, 1, 2000 ), 'valid_date fractional day' );
ok( valid_date( 1, 1, 0 ),      'valid_date year 0' );
ok( valid_date( 1, 1, -44 ),    'valid_date negative year' );
is( days_in_month( 2, 2100 ), 28, 'February 2100 has 28 days' );
is( days_in_month( 2, 2400 ), 29, 'February 2400 has 29 days' );
is( days_in_month( 12, 2001 ), 31, 'December has 31 days' );
is( is_leap(1900), 0, '1900 is not a leap year' );
is( is_leap(2000), 1, '2000 is a leap year' );
is( is_leap(2100), 0, '2100 is not a leap year' );
is( is_leap(1600), 1, '1600 is a leap year' );
is( is_leap(0),    1, 'year 0 is a leap year' );
is( is_leap(-4),   1, 'year -4 is a leap year' );
is( is_leap(-100), 0, 'year -100 is not a leap year' );

# year 0 and the current year
is( doomsday(0), 2, 'doomsday(0): year 0 repeats year 2000 (400 year cycle)' );
my $this_year = ( localtime(time) )[5] + 1900;
is( doomsday(), doomsday($this_year), 'doomsday() is the current year' );
is( dayofweek( 1, 3, 0 ), 3, '1 March, year 0 was a Wednesday' );

is_deeply( \@warnings, [], 'no warnings were printed' );

done_testing();
