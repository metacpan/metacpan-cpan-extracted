package Date::DayOfWeek::Nails;
use Date::DayOfWeek qw();
use Date::DayOfWeek::Lore ();

use strict;
use warnings;

require Exporter;
our ( @ISA, @EXPORT, $VERSION );
@ISA = qw(Exporter);

@EXPORT = qw( nails );
$VERSION = '2.032';

=head1 NAME

Date::DayOfWeek::Nails - Cut your nails on a Friday, cut them for woe ...

=head1 SYNOPSIS

    use Date::DayOfWeek::Nails;
    $advice = nails( 25, 10, 1971 ); # day month year

=head1 DESCRIPTION

 Cut your nails on a Monday, cut them for news.
 Cut your nails on a Tuesday, a new pair of shoes.
 Cut your nails on a Wednesday, cut them for health.
 Cut your nails on a Thursday, cut them for wealth.
 Cut your nails on a Friday, cut them for woe.
 Cut your nails on a Saturday, a journey to go.
 Cut your nails on a Sunday, you cut them for evil,
 For all the next week you'll be ruled by the devil.

Yes, this is strange. And I'm looking for the source of these beliefs.
I think I probably have to read a few more chapters. But this amused
me, so here it is.

The reference for this is The Oxford Companion to the Year, however,
it does not say exactly where this rhyme comes from.

=head1 FUNCTIONS

=head2 nails

    $advice = nails( 25, 10, 1971 ); # day month year
    $advice = nails( $datetime );
    $advice = nails();             # today

Takes a day, a month and a year, and returns the text for the day of the week
that date falls on. It is exported by default. A DateTime object (or any
object with C<day>, C<month> and C<year> methods) may be given instead of
the three numbers. With no arguments, the answer is for today.

The rhyme for Sunday has two lines. They are joined with a newline.

Since version 2.000 the text comes from the C<nails> data file, and
C<nails()> is a short way of calling
C<< Date::DayOfWeek::Lore::lore( $day, $month, $year, 'nails' ) >>. Use
L<Date::DayOfWeek::Lore/lore> for the other traditions, and for options.
C<lore()> joins Sunday's two lines with a space; C<nails()> keeps the
newline it has always used.

The date has to exist, in the Gregorian calendar. A date such as 30 February
(or 29 February 1900), too many or too few arguments, or a non-numeric part
makes it croak. Earlier versions quietly used today's date if the day, month
or year was 0 or empty.

=cut

sub nails {
    my @date = Date::DayOfWeek::_date_or_today( 'nails', @_ );
    my ( $text, %extra ) = Date::DayOfWeek::Lore::lore_row( @date, 'nails' );
    return $extra{lines} ? join( "\n", @{ $extra{lines} } ) : $text;
}

1;

=head1 ERRORS

These croak, so the message names the line of your code that made the call.

=over 4

=item nails() takes a day, month and year, or no arguments for today

There were one or two arguments, or more than three. One argument is
allowed only when it is an object with C<day>, C<month> and C<year>
methods.

=item Not a valid date (day, month, year): ...

The three values are not a real date in the Gregorian calendar: a day or
month that is not a whole number, a month outside 1 to 12, a day outside
the length of the month (30 February, 29 February 1900), or a year that is
not an integer. A day, month or year of 0 or an empty string is an error,
not today.

=item Cannot get a date from ...

You passed one argument that is a reference, but not a date object: it
has no C<local_rd_values> or C<utc_rd_values> method (as DateTime and the
DateTime::Calendar modules have), and not all of C<day>, C<month> and
C<year>.

=back

=head1 SEE ALSO

L<Date::Doomsday>

L<Date::DayOfWeek::Lore>, which reads this and every other tradition.

L<Date::DayOfWeek>, and the other rhymes: L<Date::DayOfWeek::Birthday>,
L<Date::DayOfWeek::Nails>, L<Date::DayOfWeek::Sneeze>

The Oxford Companion to the Year (Bonnie Blackburn and Leofranc
Holford-Strevens. Oxford Press.)

=head1 AUTHOR

Rich Bowen ( rbowen@rcbowen.com )

=cut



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
