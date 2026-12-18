package Date::Easter;

=head1 NAME

Date::Easter - Calculates Easter for any given year

=head1 SYNOPSIS

  use Date::Easter;
  ($month, $day) = julian_easter(1752);       # (3, 29)
  ($month, $day) = easter(1753);              # (4, 22)
  ($month, $day) = gregorian_easter(1753);    # (4, 22)
  ($month, $day) = orthodox_easter(1823);     # (5, 4)

  use Date::Easter qw(moveable_feast moveable_feasts easter_datetime);
  ($month, $day) = moveable_feast('good_friday', 2026);    # (4, 3)
  ($month, $day) = moveable_feast('pentecost', 2026, 'orthodox');    # (5, 31)
  $dt = easter_datetime(2026);                # DateTime for 2026-04-05

=head1 DESCRIPTION

Calculates Easter for a given year.

easter() is, for the moment, an alias to gregorian_easter(), since
that's what most people use now. The thought was to somehow know which of the
other methods to call, that that proved to be rather sticky.

There are three Easters. Western churches use the Gregorian calendar.
Orthodox churches find Easter in the Julian calendar, which is now 13
days behind the Gregorian calendar (14 days from March 1, 2100). The
functions here return the date on the calendar named, except that
C<orthodox_easter> gives the Gregorian date of the Orthodox Easter, which
is the date you will see on a wall calendar. C<julian_easter> gives the
Julian date of the same day, so for any year C<julian_easter> and
C<orthodox_easter> are the same day, written in two calendars.

Every function takes a year from 1 to 1,000,000,000. Years before 1583
use the calendar as if it had always existed ("proleptic"), so
C<gregorian_easter(1500)> says when Easter would have been if the Gregorian
calendar had been in use. Nobody used it: it began in 1582.

Easter is always a Sunday, between March 22 and April 25 in the Gregorian
calendar, and between March 22 and April 25 in the Julian calendar.

A year that is missing, not a whole number, below 1, or too large is an
error, and the functions C<croak>. See L</ERRORS>.

=cut

use strict;
use warnings;
use Carp qw(croak);
use Exporter 'import';

our @EXPORT    = qw( julian_easter gregorian_easter orthodox_easter easter );
our @EXPORT_OK = ( @EXPORT, qw( moveable_feast moveable_feasts easter_datetime ) );
our %EXPORT_TAGS = ( all => [@EXPORT_OK] );
our $VERSION   = '1.29';

=pod

Date::Easter provides the following functions:

=head2 julian_easter

    ( $month, $day ) = julian_easter( $year );

Returns the month and day of easter in the given year, in the Julian
calendar. The date is a Julian date: C<julian_easter(2026)> is (3, 30),
March 30 on the Julian calendar, which is April 12 on a Gregorian wall
calendar.

=cut

sub julian_easter {
    my ($year) = @_;
    _check_year($year);
    my ( $G, $I, $J, $L, $month, $day, );
    $G     = $year % 19;
    $I     = ( 19 * $G + 15 ) % 30;
    $J     = ( $year + int( $year / 4 ) + $I ) % 7;
    $L     = $I - $J;
    $month = 3 + int( ( $L + 40 ) / 44 );
    $day   = $L + 28 - ( 31 * ( int( $month / 4 ) ) );
    return ( $month, $day );
}

=head2 gregorian_easter

    ( $month, $day ) = gregorian_easter( $year );

Returns the month and day of easter in the given year, in the
Gregorian calendar, which is what most of the world uses.

In scalar context it returns the day, because that is the last item
of the list.

=cut

sub gregorian_easter {
    my ($year) = @_;
    _check_year($year);
    my ( $G, $C, $H, $I, $J, $L, $month, $day, );
    $G = $year % 19;
    $C = int( $year / 100 );
    $H = ( $C - int( $C / 4 ) - int( ( 8 * $C + 13 ) / 25 ) + 19 * $G + 15 ) % 30;
    $I = $H - int( $H / 28 ) *
      ( 1 - int( $H / 28 ) * int( 29 / ( $H + 1 ) ) * int( ( 21 - $G ) / 11 ) );
    $J     = ( $year + int( $year / 4 ) + $I + 2 - $C + int( $C / 4 ) ) % 7;
    $L     = $I - $J;
    $month = 3 + int( ( $L + 40 ) / 44 );
    $day   = $L + 28 - ( 31 * int( $month / 4 ) );
    return ( $month, $day );
}

=head2 easter

    ( $month, $day ) = easter( $year );

Returns the month and day of easter in the given year, in the
Gregorian calendar, which is what most of the world uses.

=cut

sub easter { return gregorian_easter(@_); }

# sub orthodox_easter {{{

=head2 orthodox_easter

    ( $month, $day ) = orthodox_easter( $year );

Returns the month and day of easter in the given year, in the
Orthodox calendar. The date is the Gregorian date of the Orthodox
Easter, so C<orthodox_easter(2026)> is (4, 12).

The Orthodox churches find Easter in the Julian calendar. This function
works that out and then converts the date to the Gregorian calendar. The
gap between the calendars is 13 days from 1900 through 2099 and 14 days
from 2100, so the Orthodox Easter moves later in the Gregorian calendar
as the centuries go by: in 2100 it falls on May 2.

From code by Pascalis Ligdas, based on original code by
Apostolos Syropoulos. Peter Kankowski supplied fixes in 2015. The date
now comes from C<julian_easter> and a Julian Day Number conversion, so it
works in any year, with no help from the system clock.

The calendars drift apart by about 3 days every 400 years. After about
the year 33,000 the Gregorian date of the Orthodox Easter falls in the
following year, which a month and a day cannot say, so
C<orthodox_easter> croaks for those years.

=cut

sub orthodox_easter {
    my ($year) = @_;
    _check_year($year);

    # The Orthodox churches work out Easter in the Julian calendar (the
    # Alexandrian computus). Take that date and re-express it in the
    # Gregorian calendar, which is how the rest of us read a calendar.
    my ( $month, $day ) = julian_easter($year);
    my ( $y, $m, $d ) = _jdn_to_gregorian( _julian_to_jdn( $year, $month, $day ) );

    # The two calendars drift apart by about 3 days every 400 years. After
    # roughly the year 33,000 the Gregorian date of the Orthodox Easter
    # lands in the next year, and a month and day alone would be wrong.
    croak "Orthodox Easter for year $year falls in Gregorian year $y"
      if $y != $year;
    return ( $m, $d );
}

#}}}

=head2 moveable_feast

    ( $month, $day ) = moveable_feast( $feast, $year );
    ( $month, $day ) = moveable_feast( $feast, $year, $calendar );

Returns the month and day of one of the feasts and fasts that are counted
from Easter. This is not exported by default.

C<$feast> is one of these names, with its distance from Easter Sunday in
days:

    clean_monday      -48   (the start of Lent in the Orthodox churches)
    ash_wednesday     -46
    palm_sunday        -7
    maundy_thursday    -3
    good_friday        -2
    holy_saturday      -1
    easter              0
    easter_monday      +1
    ascension         +39
    pentecost         +49
    trinity_sunday    +56

C<$calendar> is C<gregorian> (the default), C<orthodox> or C<julian>. The
first two give Gregorian dates. C<julian> gives the date on the Julian
calendar, as C<julian_easter> does. Every name works with every calendar,
whether or not that church keeps the day: the date is always Easter plus
the distance. (Ash Wednesday in the Orthodox calendar is not observed, for
example. Orthodox Lent begins on Clean Monday.)

It croaks on an unknown feast or calendar, on a bad year, and when the
feast would fall in another year (Orthodox, after about the year 33,000).

=cut

my %FEAST = (
    clean_monday    => -48,
    ash_wednesday   => -46,
    palm_sunday     => -7,
    maundy_thursday => -3,
    good_friday     => -2,
    holy_saturday   => -1,
    easter          => 0,
    easter_monday   => 1,
    ascension       => 39,
    pentecost       => 49,
    trinity_sunday  => 56,
);
my @FEAST_ORDER = sort { $FEAST{$a} <=> $FEAST{$b} } keys %FEAST;

my %CALENDAR = (
    gregorian => sub { _gregorian_to_jdn( $_[0], gregorian_easter( $_[0] ) ) },
    orthodox  => sub { _julian_to_jdn( $_[0], julian_easter( $_[0] ) ) },
    julian    => sub { _julian_to_jdn( $_[0], julian_easter( $_[0] ) ) },
);

# The date of a day counted from Easter, as (year, month, day), written in
# the calendar the reader expects: Julian for 'julian', else Gregorian.
sub _feast_date {
    my ( $offset, $year, $calendar ) = @_;
    my $jdn = $CALENDAR{$calendar}->($year) + $offset;
    my ( $y, $m, $d ) = $calendar eq 'julian' ? _jdn_to_julian($jdn) : _jdn_to_gregorian($jdn);
    return ( $y, $m, $d );
}

sub _check_calendar {
    my $calendar = defined $_[0] ? $_[0] : 'gregorian';
    croak "Unknown calendar '$calendar' (use gregorian, orthodox or julian)"
      unless exists $CALENDAR{$calendar};
    return $calendar;
}

sub moveable_feast {
    my ( $feast, $year, $calendar ) = @_;
    croak "Feast is required" unless defined $feast;
    croak "Unknown feast '$feast'" unless exists $FEAST{$feast};
    _check_year($year);
    $calendar = _check_calendar($calendar);
    my ( $y, $m, $d ) = _feast_date( $FEAST{$feast}, $year, $calendar );
    croak "$feast for year $year falls in year $y" if $y != $year;
    return ( $m, $d );
}

=head2 moveable_feasts

    @feasts = moveable_feasts( $year );
    @feasts = moveable_feasts( $year, $calendar );
    for my $feast (@feasts) {
        my ( $name, $month, $day ) = @$feast;
        ...
    }

Returns every feast that C<moveable_feast> knows, as a list of
C<[ $name, $month, $day ]>, in calendar order. This is not exported by
default.

=cut

sub moveable_feasts {
    my ( $year, $calendar ) = @_;
    return map { [ $_, moveable_feast( $_, $year, $calendar ) ] } @FEAST_ORDER;
}

=head2 easter_datetime

    $dt = easter_datetime( $year );
    $dt = easter_datetime( $year, feast => 'good_friday', calendar => 'orthodox' );
    $dt = easter_datetime( $datetime_object );

Returns a L<DateTime> object for Easter (or another feast) at midnight,
in the Gregorian calendar. This is not exported by default. L<DateTime>
is loaded only when you call this function, so Date::Easter does not need
it otherwise.

The first argument is a year, or any object with a C<year> method (a
DateTime, for example), in which case that object's year is used. The
options are C<feast> (default C<easter>), C<calendar> (default
C<gregorian>) and C<time_zone> (default C<floating>).

DateTime has no Julian calendar, so C<julian> gives the same day as
C<orthodox>: the Gregorian date of the Julian Easter.

=cut

sub easter_datetime {
    my ( $year, %opt ) = @_;
    $year = $year->year if ref $year && eval { $year->can('year') };
    my $feast    = defined $opt{feast} ? $opt{feast} : 'easter';
    my $calendar = _check_calendar( $opt{calendar} );
    croak "Unknown feast '$feast'" unless exists $FEAST{$feast};
    _check_year($year);
    eval { require DateTime; 1 } or croak "easter_datetime needs the DateTime module";

    # DateTime is always Gregorian, so a Julian date is read as the
    # Gregorian date of the same day.
    my ( $y, $m, $d ) = _jdn_to_gregorian( $CALENDAR{$calendar}->($year) + $FEAST{$feast} );
    return DateTime->new(
        year      => $y,
        month     => $m,
        day       => $d,
        time_zone => defined $opt{time_zone} ? $opt{time_zone} : 'floating',
    );
}

# Croak unless the year is a whole number from 1 to MAX_YEAR.
use constant MAX_YEAR => 1_000_000_000;

sub _check_year {
    my $year = $_[0];
    croak "Year is required" unless defined $year;
    croak "Year must be a positive whole number, not '$year'"
      unless $year =~ /\A\+?[0-9]+\z/ && $year >= 1;
    croak "Year $year is too large (the limit is " . MAX_YEAR . ")"
      if $year > MAX_YEAR;
    $_[0] = $year + 0;
    return 1;
}

# Julian Day Numbers, from the standard integer algorithms. Years here
# are always 1 or more, so integer division never sees a negative number.
sub _to_jdn {
    my ( $y, $m, $d, $gregorian ) = @_;
    my $a  = int( ( 14 - $m ) / 12 );
    my $y2 = $y + 4800 - $a;
    my $m2 = $m + 12 * $a - 3;
    my $jdn = $d + int( ( 153 * $m2 + 2 ) / 5 ) + 365 * $y2 + int( $y2 / 4 );
    $jdn += $gregorian
      ? -int( $y2 / 100 ) + int( $y2 / 400 ) - 32045
      : -32083;
    return $jdn;
}

sub _gregorian_to_jdn { return _to_jdn( @_[ 0 .. 2 ], 1 ) }
sub _julian_to_jdn    { return _to_jdn( @_[ 0 .. 2 ], 0 ) }

sub _from_jdn {
    my ( $jdn, $gregorian ) = @_;
    my ( $b, $c );
    if ($gregorian) {
        my $a = $jdn + 32044;
        $b = int( ( 4 * $a + 3 ) / 146097 );
        $c = $a - int( 146097 * $b / 4 );
    }
    else {
        $b = 0;
        $c = $jdn + 32082;
    }
    my $d   = int( ( 4 * $c + 3 ) / 1461 );
    my $e   = $c - int( 1461 * $d / 4 );
    my $m   = int( ( 5 * $e + 2 ) / 153 );
    my $day = $e - int( ( 153 * $m + 2 ) / 5 ) + 1;
    my $month = $m + 3 - 12 * int( $m / 10 );
    my $year  = 100 * $b + $d - 4800 + int( $m / 10 );
    return ( $year, $month, $day );
}

sub _jdn_to_gregorian { return _from_jdn( $_[0], 1 ) }
sub _jdn_to_julian    { return _from_jdn( $_[0], 0 ) }

1;

=head1 ERRORS

All of these C<croak>, so the message names the line of your program
that made the call.

=over 4

=item Year is required

No year, or C<undef>.

=item Year must be a positive whole number, not '...'

The year is zero, negative, fractional, empty, has spaces or an exponent
(C<'1e3'>), or is text. A leading plus sign and leading zeros are fine.
There is no year 0 in the Julian or Gregorian calendars. Easter was not
yet kept in the earlier years that a negative number would mean.

=item Year ... is too large (the limit is 1000000000)

Years above a billion are refused, so the integer arithmetic stays exact.

=item Orthodox Easter for year ... falls in Gregorian year ...

See C<orthodox_easter>.

=item Unknown feast '...', Unknown calendar '...', Feast is required

From C<moveable_feast>, C<moveable_feasts> and C<easter_datetime>.

=item easter_datetime needs the DateTime module

DateTime is not installed.

=item ... for year ... falls in year ...

A feast from C<moveable_feast> would land in a different year (Orthodox,
after about the year 33,000).

=back

=head1 EXPORTS

By default: C<julian_easter>, C<gregorian_easter>, C<orthodox_easter> and
C<easter>. On request, or all at once with C<:all>: C<moveable_feast>,
C<moveable_feasts> and C<easter_datetime>.

=head1 AUTHOR

Rich Bowen <rbowen@rcbowen.com>

=head1 To Do

Since the dates that various countries switched to the Gregorian
calendar vary greatly, it's hard to figure out when to use
which method. Perhaps some sort of locale checking would be
cool?

=head1 Other Comments

Yes, Date::Manip already has code in it to do this. But Date::Manip
is very big, and rather slow. I needed something faster and
smaller, and did not need all that other stuff. And I have a real
interest in date calculations, so I thought this would be fun.
Date::Manip is a very cool module. I use it myself.

See also L<https://www.tondering.dk/claus/cal/easter.php>
for more details on calculating Easter.

And many thanks to Simon Cozens who provided me with the code for the
orthodox_easter function.

The tests check every year from 1 to 8999 against python-dateutil and the
Julian Day formulas of Jean Meeus, and many years against ncal(1) from
BSD and macOS. An older table at
L<http://www.chariot.net.au/~gmarts/eastcalc.htm> supplied the first
tests.

The script 'easter' is just a simple way to find out when easter falls
in a given year. Type 'easter' to find easter for this year, and 'easter
1983' to find when easter falls in 1983. It also takes several years,
C<--calendar gregorian|orthodox|julian>, C<--iso> and C<--feasts>.
Type C<easter --help> for the list.

=head1 SEE ALSO

L<DateTime>, L<Date::Manip>, L<Date::Calc>, the C<ncal> command, and
L<bin/easter>.

=head1 LICENSE

Copyright 2000-2026 Rich Bowen.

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
