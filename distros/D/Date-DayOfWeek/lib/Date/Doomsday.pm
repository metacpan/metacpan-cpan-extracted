package Date::Doomsday;

use strict;
use warnings;
use Carp;
our ( @ISA, @EXPORT, $VERSION );

require Exporter;
@ISA = qw(Exporter);

@EXPORT = qw( doomsday );
$VERSION = '2.032';

# sub doomsday {{{

sub doomsday {
    croak "doomsday() takes at most one argument, a year" if @_ > 1;

    # localtime returns the year minus 1900. The old code forgot to add the
    # 1900 back, and so answered for the year 126.
    my $year = @_ ? shift : ( localtime(time) )[5] + 1900;

    croak "Year must be an integer, not "
        . ( defined $year ? "'$year'" : 'undef' )
        unless defined $year && $year =~ /^[-+]?\d+$/;

    # Years before 1583 are in the proleptic Gregorian calendar. See the
    # documentation. (The old code warned here and returned the same answer.)
    my $century = $year - ( $year % 100 );

    my $base = ( 3, 2, 0, 5 )[ ( ($century - 1500)/100 )%4 ];

    my $twelves = int ( ( $year - $century )/12);
    my $rem = ( $year - $century ) % 12;
    my $fours = int ($rem/4);

    my $doomsday = $base + ($twelves + $rem + $fours)%7;

    return $doomsday % 7;
}#}}}

1;

=head1 NAME

Date::Doomsday - Determine doomsday for a given year

=head1 SYNOPSIS

    use Date::Doomsday;
    $doomsday = doomsday(1945);    # 3, a Wednesday
    $doomsday = doomsday();        # doomsday in the current year

=head1 DESCRIPTION

Doomsday is a concept invented by John Horton Conway to make it easier to
figure out what day of the week particular events occur in a given year.

=head1 FUNCTIONS

=head2 doomsday

    $doomsday = doomsday( 1945 );

Returns the day of the week (in the range 0..6, with 0 = Sunday, 1 = Monday,
and so on to 6 = Saturday) of doomsday in the particular year given. If no
year is specified, the current year is assumed. Exported by default.

The year is an integer. Year 0 and negative years are accepted, using
astronomical numbering (year 0 is 1 BCE). The Gregorian leap rules are used
for every year, including those before 1583, when the Gregorian calendar did
not yet exist; this is the "proleptic Gregorian calendar". Keep that in mind
for dates from before the calendar change of the place you care about.
Earlier versions printed a warning for years before 1583. That warning is
gone, because the answer was the same.

=head2 Edge years

The weekday of doomsday in years that sit at a boundary, all tested:

    Year    Doomsday
    -400    Tuesday
    -100    Wednesday
    -1      Sunday
    0       Tuesday
    1582    Sunday
    1752    Tuesday
    1900    Wednesday
    2000    Tuesday
    2100    Sunday
    9999    Sunday

The pattern repeats every 400 years, so the doomsday of -400, 0 and 2000 is
the same.

=head1 ERRORS

C<doomsday> croaks if the year is not an integer (including an explicit
C<undef> or an empty string), or if it is given more than one argument.
Earlier versions treated a year of 0 or C<undef> as the current year. Call
C<doomsday()> with no argument for the current year.

=head1 Doomsday

Doomsday is a simple way to find out what day of the week any event occurs, in
any year. It was invented by Dr John Horton Conway.

In conjunction with Date::DayOfWeek, it can calculate the day of the
week for any date in the Gregorian calendar.

The concept of doomsday is simple: If you know this special day
(called "doomsday") for a given year, you can figure out the day of
the week for any other day that year by a few simple calculations that
you can do in your head, thus:

The last day of February is doomsday. That's the 28th most years, and
the 29th in leap years.

The Nth day of the Nth month is doomsday, for even values of N. That
is, 4/4 (April 4), 6/6, 8/8, 10/10, and 12/12, are all doomsdays.
(That is, if doomsday is Wednesday, as it is in 2001, then October 10
will also be a Wednesday.)

For odd months, after March, the following mnemonic will help you
remember: "I work from 9-5 at the 7-11." (For those of you not living
in the USA, you might like to know that 7-11 is the name of a chain of
stores.) What this means is that 9/5 (September 5) and 5/9 (May 9) are
both doomsday. Likewise, 7/11 and 11/7 are doomsday.

The 0th day of March is always doomsday.

The last day of January is doomsday in most years, and the day after
the last day of January (think January 32nd) is doomsday in leap
years.

So, if you know the above, and you want to figure out what day of the
week a particular day is, you do something like the following:

When is Christmas in 2001? Doomsday in 2001 is Wednesday. So December
12 is Wednesday. Count forward 2 week, and find that December 26 is a
Wednesday. So Christmas (December 25) is a Tuesday.

The weekday of doomsday itself comes from the century and the year. Each
century has an anchor day (Tuesday for the 2000s, Sunday for the 2100s,
Friday for the 1800s, Wednesday for the 1900s) and the anchors repeat every
400 years. The two digit year is then divided by 12, and the quotient, the
remainder, and the number of fours in the remainder are added to the anchor
day. That is what this module does.

For more information about the origins and mathematics surrounding
doomsday, see the following web sites:

L<http://rudy.ca/doomsday.html>

L<http://quasar.as.utexas.edu/BillInfo/doomsday.html>

L<https://en.wikipedia.org/wiki/Doomsday_rule>

=head1 SEE ALSO

L<Date::DayOfWeek>, which turns doomsday into the weekday of any date.

L<Date::DayOfWeek::Birthday>, L<Date::DayOfWeek::Nails>, and
L<Date::DayOfWeek::Sneeze>

=head1 AUTHOR

Rich Bowen (rbowen@rcbowen.com)

=head1 LICENSE

Copyright 2001-2026 Rich Bowen.

Licensed under the Apache License, Version 2.0 (the "License"); you may
not use this file except in compliance with the License. You may obtain a
copy of the License in the F<LICENSE> file, or at
L<https://www.apache.org/licenses/LICENSE-2.0>.

Unless required by applicable law or agreed to in writing, software
distributed under the License is distributed on an "AS IS" BASIS, WITHOUT
WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied. See the
License for the specific language governing permissions and limitations
under the License.

=cut
