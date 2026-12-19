package Date::Passover;
use strict;
use warnings;
use Carp;
use Exporter ();
use Scalar::Util qw(blessed);

our $VERSION   = '2.07';
our @ISA       = qw(Exporter);
our @EXPORT    = qw(passover roshhashanah);
our @EXPORT_OK = qw(yomkippur sukkot purim shavuot hanukkah);
our %EXPORT_TAGS = ( all => [ @EXPORT, @EXPORT_OK ] );

=head1 NAME

Date::Passover - When is Passover? When is Rosh Hashanah?

=head1 SYNOPSIS

  use Date::Passover;

  ($month, $day ) = roshhashanah( 1997 );     # 10, 2
  $date_obj = roshhashanah( 1997 );           # 1997-10-02

  ( $month, $day ) = passover( 1997 );        # 4, 22
  $date_obj = passover( 1997 );             # 1997-04-22

  use Date::Passover qw(:all);
  print scalar yomkippur(2026), "\n";        # 2026-09-21
  print hanukkah(2026)->dow, "\n";            # 6, a Saturday

=head1 DESCRIPTION

Calculate the date of Passover or Rosh Hashanah for any given year.

Years are Gregorian years from 1 to 9999. The dates are the civil
(Gregorian) dates of the first day of the holiday. Jewish holidays begin at
sundown the evening before, so Passover 1996 is listed as 4 April, and the
seder is the evening of 3 April.

The calendar is worked out exactly, with integer arithmetic, using the
method from I<Calendrical Calculations> by Nachum Dershowitz and Edward
Reingold. Version 1 of this module used the Gauss/Conway approximation,
which only worked for 1900 to 2099. Every year from 1 to 9999 has been
checked against the Python F<convertdate> library, and Passover is always
163 days before the Rosh Hashanah that falls in the same Gregorian year.

Dates before 1583 are in the proleptic Gregorian calendar, the same
calendar extended backwards. Gregorian years drift against Hebrew years by
about a day every 231 years, so Rosh Hashanah is not always between 5
September and 5 October in the far past or future.

=head2 The postponement rules

The Hebrew calendar moves Rosh Hashanah later (the I<dehiyyot>) so that it
never falls on a Sunday, Wednesday or Friday (I<lo ADU rosh>), moves it when
the new moon is at or after noon (I<molad zaken>), and keeps years from
being 356 days (I<BeTUTeKaPoT>) or 382 days (I<GaTaRaD>) long. All four are
applied. The tests check the weekday of Rosh Hashanah and the length of the
year for every year from 1 to 9999.

=cut

# The Hebrew calendar, by arithmetic. This is the method from Dershowitz
# and Reingold's "Calendrical Calculations", using integers only.
#
# Day numbers are R.D. (Rata Die) numbers: day 1 is 1 January of the year
# 1 in the proleptic Gregorian calendar, and day N mod 7 is the weekday
# with 0 for Sunday.
my $HEBREW_EPOCH = -1373427;    # Tishri 1 of Hebrew year 1

# Days from the Hebrew epoch to the molad of Tishri of a Hebrew year, with
# two of the four postponement rules (dehiyyot) applied: molad zaken
# (a molad at or after noon moves the new year a day), and the rule that
# the new year may not fall on Sunday, Wednesday or Friday (lo ADU rosh).
# GaTaRaD and BeTUTeKaPoT are handled in _new_year.
sub _elapsed_days {
    my $hyear  = shift;
    my $months = int( ( 235 * $hyear - 234 ) / 19 );
    my $parts  = 12084 + 13753 * $months;
    my $days   = 29 * $months + int( $parts / 25920 );
    $days++ if ( 3 * ( $days + 1 ) ) % 7 < 3;
    return $days;
}

# R.D. of Rosh Hashanah (Tishri 1) of a Hebrew year.
sub _new_year {
    my $hyear = shift;
    my $ny0   = _elapsed_days( $hyear - 1 );
    my $ny1   = _elapsed_days($hyear);
    my $ny2   = _elapsed_days( $hyear + 1 );

    # BeTUTeKaPoT: a year may not be 356 days; GaTaRaD: the year before
    # may not be 382 days.
    my $delay = 0;
    if    ( $ny2 - $ny1 == 356 ) { $delay = 2 }
    elsif ( $ny1 - $ny0 == 382 ) { $delay = 1 }
    return $HEBREW_EPOCH + $ny1 + $delay;
}

# R.D. of Rosh Hashanah in a Gregorian year. Rosh Hashanah in Gregorian
# year Y begins Hebrew year Y + 3761.
sub _roshhashanah_rd { _new_year( $_[0] + 3761 ) }

# Passover (15 Nisan) is always 163 days before the Rosh Hashanah that
# falls in the same Gregorian year.
sub _passover_rd { _roshhashanah_rd( $_[0] ) - 163 }

# R.D. to Gregorian (year, month, day), valid for R.D. > -305.
sub _rd_to_gregorian {
    my $z   = shift() + 719468 - 719163;
    my $era = int( $z / 146097 );
    my $doe = $z - $era * 146097;
    my $yoe = int( ( $doe - int( $doe / 1460 ) + int( $doe / 36524 )
                     - int( $doe / 146096 ) ) / 365 );
    my $y   = $yoe + $era * 400;
    my $doy = $doe - ( 365 * $yoe + int( $yoe / 4 ) - int( $yoe / 100 ) );
    my $mp  = int( ( 5 * $doy + 2 ) / 153 );
    my $d   = $doy - int( ( 153 * $mp + 2 ) / 5 ) + 1;
    my $m   = $mp < 10 ? $mp + 3 : $mp - 9;
    $y++ if $m <= 2;
    return ( $y, $m, $d );
}

my ( $MIN_YEAR, $MAX_YEAR ) = ( 1, 9999 );

# Accept a plain year, or any object with a year method (a DateTime, for
# instance, or one of these dates). Croak on anything else.
sub _year_arg {
    my ( $sub, @args ) = @_;
    croak "$sub: a year is required" unless @args && defined $args[0];
    my $year = $args[0];
    $year = $year->year if blessed($year) && $year->can('year');
    croak "$sub: year '$year' is not an integer"
      unless $year =~ /\A[+-]?\d+\z/;
    $year += 0;
    croak "$sub: year $year is out of range ($MIN_YEAR to $MAX_YEAR)"
      if $year < $MIN_YEAR || $year > $MAX_YEAR;
    return $year;
}

sub _result {
    my $rd = shift;
    return Date::Passover::Day->_from_rd($rd) unless wantarray;
    my ( undef, $month, $day ) = _rd_to_gregorian($rd);
    return ( $month, $day );
}

=head1 FUNCTIONS

=head2 passover( YEAR )

In list context, returns the month and day of the first day of Passover
(15 Nisan) in the given Gregorian year. In scalar context returns a
L</Date::Passover::Day> object.

=cut

sub passover {
    my $year = _year_arg( 'passover', @_ );
    return _result( _passover_rd($year) );
}

=head2 roshhashanah( YEAR )

In list context, returns the month and day of Rosh Hashanah (1 Tishri,
the first day of the Hebrew year) in the given Gregorian year. In scalar
context returns a L</Date::Passover::Day> object.

=cut

sub roshhashanah {
    my $year = _year_arg( 'roshhashanah', @_ );
    return _result( _roshhashanah_rd($year) );
}

=head2 yomkippur( YEAR )

Yom Kippur (10 Tishri), nine days after Rosh Hashanah in the same year.
Not exported by default.

=cut

sub yomkippur {
    my $year = _year_arg( 'yomkippur', @_ );
    return _result( _roshhashanah_rd($year) + 9 );
}

=head2 sukkot( YEAR )

The first day of Sukkot (15 Tishri), fourteen days after Rosh Hashanah in
the same year. Not exported by default.

=cut

sub sukkot {
    my $year = _year_arg( 'sukkot', @_ );
    return _result( _roshhashanah_rd($year) + 14 );
}

=head2 purim( YEAR )

Purim (14 Adar, or 14 Adar II in a leap year), thirty days before Passover.
Not exported by default.

=cut

sub purim {
    my $year = _year_arg( 'purim', @_ );
    return _result( _passover_rd($year) - 30 );
}

=head2 shavuot( YEAR )

The first day of Shavuot (6 Sivan), fifty days after the first day of
Passover. Not exported by default.

=cut

sub shavuot {
    my $year = _year_arg( 'shavuot', @_ );
    return _result( _passover_rd($year) + 50 );
}

=head2 hanukkah( YEAR )

The first day of Hanukkah (25 Kislev), which falls in November or December
of the given Gregorian year. Kislev starts 30 days after Rosh Hashanah,
plus one more when Heshvan has 30 days (in a year of 355 or 385 days).
Not exported by default.

=cut

sub hanukkah {
    my $year   = _year_arg( 'hanukkah', @_ );
    my $rh     = _roshhashanah_rd($year);
    my $length = _new_year( $year + 3762 ) - $rh;
    my $heshvan = $length % 10 == 5 ? 30 : 29;
    return _result( $rh + 30 + $heshvan + 24 );
}

package Date::Passover::Day;
use strict;
use warnings;
use Carp;

use overload
  '""'     => sub { $_[0]->ymd },
  '<=>'    => sub { my ( $a, $b, $swap ) = @_;
                    my $r = $a->{rd} <=> ( ref $b ? $b->{rd} : $b );
                    return $swap ? -$r : $r },
  'bool'   => sub { 1 },
  fallback => 1;

our $VERSION = '2.07';

sub _from_rd {
    my ( $class, $rd ) = @_;
    my ( $y, $m, $d ) = Date::Passover::_rd_to_gregorian($rd);
    return bless { rd => $rd, year => $y, month => $m, day => $d }, $class;
}

sub year  { $_[0]{year} }
sub month { $_[0]{month} }
sub day   { $_[0]{day} }
sub rd    { $_[0]{rd} }
sub dow   { $_[0]{rd} % 7 }
sub ymd   { sprintf '%04d-%02d-%02d', @{ $_[0] }{qw(year month day)} }
sub ical  { sprintf '%04d%02d%02dT000000Z', @{ $_[0] }{qw(year month day)} }
sub utc_rd_values { ( $_[0]{rd}, 0, 0 ) }

# A DateTime object for this day (a floating date). DateTime is loaded
# only when you ask for it, so it is not a prerequisite.
sub datetime {
    my $self = shift;
    require DateTime;
    return DateTime->new(
        year => $self->{year}, month => $self->{month}, day => $self->{day},
    );
}

1;

=head1 Date::Passover::Day

In scalar context every function returns a Date::Passover::Day object.
This replaces the Date::ICal object that version 1 returned, so
Date::ICal is no longer needed. The object prints as C<YYYY-MM-DD>, and
compares with C<< < >>, C<< == >> and so on by day.

=over 4

=item year, month, day

The Gregorian date. The month is 1 to 12.

=item ymd

The date as C<YYYY-MM-DD>.

=item ical

The date in the form Date::ICal gave it, C<YYYYMMDDT000000Z>.

=item dow

The day of the week, 0 for Sunday through 6 for Saturday.

=item rd

The Rata Die day number: 1 is 1 January of year 1.

=item utc_rd_values

Returns C<( $rd, 0, 0 )>, so C<< DateTime->from_object( object => $day ) >>
works.

=item datetime

Returns a L<DateTime> object for the day. DateTime is loaded when you call
this, and is not a prerequisite of this module.

=back

=head1 EXPORTS

C<passover> and C<roshhashanah> are exported by default.
C<yomkippur>, C<sukkot>, C<purim>, C<shavuot> and C<hanukkah> are exported
on request, and all seven with C<:all>.

=head1 ERRORS

Every function croaks, with a message that names the function, if the year
is missing, is not an integer, or is outside 1 to 9999. Version 1 only
carped for years outside 1900 to 2099 and returned an answer anyway. The
year may also be an object with a C<year> method, such as a L<DateTime>.

=head1 BUGS

None yet, but I expect I'll take care of that pretty soon.

=head1 SUPPORT

Email the author, or post to the datetime@perl.org mailing list. Bugs and
patches are welcome at L<https://github.com/rbowen/date-passover/issues>.

=head1 AUTHOR

	Rich Bowen
	CPAN ID: RBOW
	rbowen@rcbowen.com
	http://www.rcbowen.com

Peter Kankowski sent the fixes to the original calculation.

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

=head1 SEE ALSO

 perl(1)
 Date::GoldenNumber
 Date::Easter
 DateTime

Date::GoldenNumber used to ship in this distribution, because version 1.x
used it. Since 2.00 Date::Passover does not need it, and in 2.07 it moved
to a distribution of its own, Date-GoldenNumber:
L<https://github.com/rbowen/date-goldennumber>. Its documentation has the
1.x Rosh Hashanah formula, with two bugs fixed.

Calendrical Calculations, by Nachum Dershowitz and Edward Reingold.

The Python convertdate library, used to check the results,
L<https://github.com/fitnr/convertdate>.

The source is at L<https://github.com/rbowen/date-passover>.

=cut
