package Date::GoldenNumber;
use strict;
use warnings;
use Carp;
use Exporter ();

our $VERSION     = '1.23';
our @ISA         = qw(Exporter);
# Give a hoot don't pollute, do not export more than needed by default
our @EXPORT      = qw(golden);

=head1 NAME

Date::GoldenNumber - Calculates the golden number used in John Conway's date calculations

=head1 SYNOPSIS

  use Date::GoldenNumber;
  $g = golden( 1992 );    # 17
  $g = golden( 2026 );    # 13

=head1 DESCRIPTION

Most of John Conway's date calculation algorithms need the golden
number, which is Remainder(Y/19) + 1. Yes, this is very simple, but it
is inconvenient to have to remember this.

The golden number says where a year falls in the 19-year Metonic cycle:
after 19 years, the phases of the moon come back to nearly the same dates.
It runs from 1 to 19, goes up by one each year, and starts again at 1.
Year 1 has golden number 2.

It is one of the two numbers behind the old Easter tables, with the
Sunday letter (L<Date::SundayLetter>). It first appears in a calendar by
Abbo of Fleury around the year 1000; around 1162 a Master William called
it the golden number "because it is more precious than the other numbers",
and calendars printed it in gold (see
L<https://en.wikipedia.org/wiki/Golden_number_(time)>).

=head1 JOHN CONWAY'S DATE CALCULATIONS

John Horton Conway (1937-2020) was a mathematician who, among much else,
invented the Doomsday rule, a way to find the weekday of any date in your
head. Two pieces of his date work are in the author's modules:

=over 4

=item The Doomsday rule

The day of the week for any date: L<Date::Doomsday> and
L<Date::DayOfWeek>, in the Date-DayOfWeek distribution
(L<https://github.com/rbowen/date-dayofweek>).

=item The golden number

This module, which his date calculations keep needing (see
L</DESCRIPTION>).

=back

See also L<https://en.wikipedia.org/wiki/John_Horton_Conway> and
L<https://en.wikipedia.org/wiki/Doomsday_rule>.

=head1 EXAMPLE: ROSH HASHANAH

This is the formula Date::Passover 1.x used for Rosh Hashanah, for the
years 1900 to 2099. It needs the golden number twice:

  use Date::GoldenNumber;
  use Time::Local qw(timegm);

  sub rosh_hashanah {
      my $year = shift;
      my $g    = golden($year);
      my $y    = $year - 1900;

      # Day of September, with a fraction
      my $day = 6.057778996 + 1.554241797 * ( ( 12 * $g ) % 19 )
          + 0.25 * ( $y % 4 ) - 0.003177794 * $y;

      # Postponements. The weekday of September int($day), 0 = Sunday.
      my $dow = ( gmtime( timegm( 0, 0, 12, 1, 8, $year )
          + ( int($day) - 1 ) * 86400 ) )[6];
      my $frac = $day - int($day);
      if ( $dow == 0 || $dow == 3 || $dow == 5 ) {
          $day++;
      }
      elsif ( $dow == 1 && $frac >= 23269 / 25920 && ( 12 * $g ) % 19 > 11 ) {
          $day++;
      }
      elsif ( $dow == 2 && $frac >= 1367 / 2160 && ( 12 * $g ) % 19 > 6 ) {
          $day += 2;
      }

      $day = int($day);
      return $day > 30 ? ( 10, $day - 30 ) : ( 9, $day );    # (month, day)
  }

  rosh_hashanah(2026);    # (9, 12): 12 September 2026

As printed here it gives the right date for every year from 1900 to 2099,
checked against the exact Hebrew calendar in L<Date::Passover> 2.x. The
1.x code had two slips that this fixes: it used 1367/2160 for the Monday
rule (it is 23269/25920), and it moved into October by subtracting 29
days instead of 30. Between them they put 30 of the 200 years a day out.
Outside 1900 to 2099 the formula drifts; Date::Passover 2.x calculates the
Hebrew calendar exactly instead.

=head1 FUNCTIONS

=head2 golden

  $g = golden( $year );

Returns the golden number, 1 to 19, of the year. C<golden> is exported by
default. Years before 1 work too: C<golden(0)> is 1 and C<golden(-1)> is
19 (year 0 is 1 BC).

=head1 ERRORS

All of these croak, so the message names the line of your code.

=over 4

=item golden: a year is required

No year, or C<undef>.

=item golden: year '...' is not an integer

The year is not a whole number (C<1996.5> and C<1e3> are not years), or is
a reference.

=item golden: takes one year

More than one argument.

=back

=head1 WHAT USES THIS MODULE

Nothing on CPAN depends on Date::GoldenNumber (checked 18 December 2026).
L<Date::Indiction>, Roman Pavlov's module for the indiction (the 15-year
cycle used to date Russian chronicles), points to it as another
medieval West European way of dating years.

From 2001 it shipped inside the Date-Passover distribution, because
Date::Passover 1.x used it for the formula above. Date::Passover 2.00
replaced that formula with an exact Hebrew calendar and stopped using it,
so in version 1.20 it moved to this distribution of its own.

For L<DateTime> users, L<DateTime::Event::Easter> has C<golden_number>,
which gives the same numbers, along with Sunday letters and epacts.

=head1 SEE ALSO

L<Date::SundayLetter>, L<Date::Doomsday>, L<Date::Easter>,
L<Date::Passover>, L<DateTime::Event::Easter>

Source and bugs: L<https://github.com/rbowen/date-goldennumber>. The
DateTime mailing list, datetime@perl.org, is a good place to ask about
calendars (L<https://lists.perl.org/list/datetime.html>).

=head1 AUTHOR

Rich Bowen (rbowen@rcbowen.com), CPAN ID RBOW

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

sub golden {
    croak "golden: takes one year" if @_ > 1;
    my $year = shift;
    croak "golden: a year is required" unless defined $year;
    croak "golden: year " . ( ref $year ? 'a reference' : "'$year'" ) . " is not an integer"
      unless !ref $year && $year =~ /\A[+-]?\d+\z/;
    my $g = ( $year % 19 ) + 1;
    return $g;
}

1;

