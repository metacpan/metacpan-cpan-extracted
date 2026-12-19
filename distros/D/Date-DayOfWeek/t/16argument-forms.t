use strict;
use warnings;
use Test::More;

use Date::DayOfWeek qw( dayofweek dayname );

# The ways a call to dayofweek() or dayname() can go wrong that the other
# error tests do not reach: a single argument that is not a reference, an
# undefined month or year, and objects that have only some of the day,
# month and year methods.

# One argument that is not a reference is not a date
for my $arg ( 5, 'x', '', 0, '2001-01-01' ) {
    eval { dayofweek($arg) };
    like( $@, qr/^dayofweek\(\) takes three arguments: day, month, year at /,
        "dayofweek('$arg') needs three arguments" );
}

# Undefined month and year have their own messages
eval { dayofweek( 1, undef, 2001 ) };
like( $@, qr/^Month must be an integer from 1 to 12, not undef at /, 'undefined month' );
eval { dayofweek( 1, 1, undef ) };
like( $@, qr/^Year must be an integer, not undef at /, 'undefined year' );
eval { dayofweek( undef, 1, 2001 ) };
like( $@, qr/^Day must be a number, not undef at /, 'undefined day' );

# Month 0 and 13, and a month with a decimal point
for my $month ( 0, 13, -1, 1.5, '', 'Jan' ) {
    eval { dayofweek( 1, $month, 2001 ) };
    like( $@, qr/^Month must be an integer from 1 to 12, not '\Q$month\E' at /,
        "month '$month' is refused" );
}

# A plus sign is accepted on the month and the year, and on the day
is( dayofweek( '+25', '+10', '+1971' ), 1, 'plus signs are accepted' );

# Objects with some of the three methods
{
    package Has::Day;       sub new { bless {}, shift } sub day { 1 }
    package Has::DayMonth;  our @ISA = ('Has::Day');    sub month { 1 }
    package Has::MonthYear; sub new { bless {}, shift } sub month { 1 } sub year { 2001 }
}
for my $class (qw( Has::Day Has::DayMonth Has::MonthYear )) {
    eval { dayofweek( $class->new ) };
    like( $@, qr/^Cannot get a date from \Q$class\E: it needs local_rd_values, utc_rd_values, or day, month and year methods at /,
        "dayofweek: $class is not enough" );
    eval { dayname( $class->new ) };
    like( $@, qr/^Cannot get a date from \Q$class\E: /, "dayname: $class is not enough" );
}

# An object may return its parts as strings
{
    package Strings::Date;
    sub new { bless {}, shift }
    sub day { '25' } sub month { '10' } sub year { '1971' }
}
is( dayofweek( Strings::Date->new ), 1, 'an object that returns strings' );
is( dayname( Strings::Date->new ), 'Monday', 'dayname with an object that returns strings' );

# An object that returns bad parts gets the usual messages
{
    package Bad::Date;
    sub new { bless {}, shift }
    sub day { 1 } sub month { 13 } sub year { 2001 }
}
eval { dayofweek( Bad::Date->new ) };
like( $@, qr/^Month must be an integer from 1 to 12, not '13' at /, 'an object with month 13' );

done_testing();
