package Date::DayOfWeek;
use Date::Doomsday qw();
use strict;
use warnings;
use Carp;
use Scalar::Util ();

require Exporter;
our ( @ISA, @EXPORT, @EXPORT_OK, $VERSION );
@ISA = qw(Exporter);

@EXPORT = qw( dayofweek );
@EXPORT_OK = qw( dayname is_leap days_in_month valid_date
    lore lore_row traditions tradition_info lore_values cycles );

# The rhyme modules call _date_or_today for their argument checks. Errors
# should name the line of the user's code, not a line in these modules.
our @CARP_NOT = qw( Date::DayOfWeek::Birthday Date::DayOfWeek::Nails
    Date::DayOfWeek::Sneeze Date::DayOfWeek::Lore Date::DayOfWeek::Cycle );
$VERSION = '2.032';

# lore() and the listing functions live in Date::DayOfWeek::Lore. They are
# loaded on first use, because Date::DayOfWeek::Lore uses this module.
# lore, traditions and cycles are also methods of the date object below.
sub lore {
    return shift->_lore(@_) if _is_day( $_[0] );
    require Date::DayOfWeek::Lore;
    goto &Date::DayOfWeek::Lore::lore;
}
sub lore_row {
    return shift->_lore_row(@_) if _is_day( $_[0] );
    require Date::DayOfWeek::Lore;
    goto &Date::DayOfWeek::Lore::lore_row;
}
sub traditions {
    return shift->_traditions(@_) if _is_day( $_[0] );
    require Date::DayOfWeek::Lore;
    goto &Date::DayOfWeek::Lore::traditions;
}
sub cycles {
    return shift->_cycles(@_) if _is_day( $_[0] );
    require Date::DayOfWeek::Lore;
    goto &Date::DayOfWeek::Lore::cycles;
}
sub tradition_info { require Date::DayOfWeek::Lore; goto &Date::DayOfWeek::Lore::tradition_info }
sub lore_values    { require Date::DayOfWeek::Lore; goto &Date::DayOfWeek::Lore::lore_values }

# --- The date object (issue #56) ---

use overload '""' => \&_as_string, fallback => 1;

sub _is_day { return Scalar::Util::blessed( $_[0] ) && $_[0]->isa(__PACKAGE__) }

sub new {
    my $class = shift;
    my @date;
    if ( @_ && ref $_[0] ) {
        @date = _from_object( shift @_ );
    }
    elsif ( @_ && defined $_[0] && $_[0] =~ /^(-?\d+)-(\d{1,2})-(\d{1,2})$/ ) {
        shift @_;
        @date = ( $3, $2, $1 );
    }
    elsif ( @_ >= 3 && !grep { !defined || ref || !/^[-+]?\d+$/ } @_[ 0 .. 2 ] ) {
        @date = splice @_, 0, 3;
    }
    elsif ( @_ % 2 || ( @_ && ( !defined $_[0] || $_[0] =~ /^[-+]?\d/ ) ) ) {
        croak "new() takes a day, month and year, a date object, a YYYY-MM-DD date, or nothing for today, "
            . "then hour => HOUR";
    }
    else {
        my ( $d, $m, $y ) = ( localtime(time) )[ 3, 4, 5 ];
        @date = ( $d, $m + 1, $y + 1900 );
    }
    croak "Not a valid date (day, month, year): " . join( ', ', map { _show($_) } @date )
        unless valid_date(@date);

    croak "new() options come in name => value pairs" if @_ % 2;
    my %opt = @_;
    for my $key ( sort keys %opt ) {
        croak "new() has no option '$key'. It takes: hour" unless $key eq 'hour';
    }
    if ( exists $opt{hour} ) {
        my $h = $opt{hour};
        croak "Hour must be a number from 0 up to 24, not " . _show($h)
            unless defined $h && !ref $h && $h =~ /^\d+(?:\.\d+)?$/ && $h < 24;
    }
    my %self = ( day => $date[0] + 0, month => $date[1] + 0, year => $date[2] + 0, hour => $opt{hour} );
    return bless \%self, ref($class) || $class;
}

sub day   { $_[0]{day} }
sub month { $_[0]{month} }
sub year  { $_[0]{year} }
sub hour  { $_[0]{hour} }

sub _dmy { @{ $_[0] }{qw( day month year )} }

sub _as_string {
    my $self = shift;
    my $y = $self->{year};
    return ( $y < 0 ? '-' : '' ) . sprintf( '%04d-%02d-%02d', abs $y, $self->{month}, $self->{day} );
}

# The object's hour, for a tradition that splits a day, unless an hour
# was given.
sub _with_hour {
    my ( $self, $name, %opt ) = @_;
    if ( defined $self->{hour} && !exists $opt{hour} ) {
        require Date::DayOfWeek::Lore;
        $opt{hour} = $self->{hour} if %{ Date::DayOfWeek::Lore::tradition_info($name)->{splits} };
    }
    return %opt;
}

sub _lore {
    my ( $self, $name, @opt ) = @_;
    require Date::DayOfWeek::Lore;
    if ( !defined $name ) {
        my %all;
        for my $n ( Date::DayOfWeek::Lore::lore_names() ) {
            my $text = Date::DayOfWeek::Lore::lore( $self->_dmy, $n, $self->_with_hour($n) );
            $all{$n} = $text if defined $text;
        }
        return \%all;
    }
    return Date::DayOfWeek::Lore::lore( $self->_dmy, $name, $self->_with_hour( $name, @opt ) );
}

sub _lore_row {
    my ( $self, $name, @opt ) = @_;
    require Date::DayOfWeek::Lore;
    Carp::croak('lore_row() needs a tradition name') unless defined $name;
    return Date::DayOfWeek::Lore::lore_row( $self->_dmy, $name, $self->_with_hour( $name, @opt ) );
}

sub _traditions {
    my $self = shift;
    return sort keys %{ $self->_lore };
}

sub cycle {
    my ( $self, $name ) = @_;
    require Date::DayOfWeek::Cycle;
    return scalar Date::DayOfWeek::Cycle::cycle_position( $name, $self->_dmy );
}

sub _cycles {
    my $self = shift;
    require Date::DayOfWeek::Cycle;
    return { map { $_ => $self->cycle($_) } Date::DayOfWeek::Cycle::cycle_names() };
}

# sub dayofweek {{{

sub dayofweek {
    # A date object (DateTime, a DateTime::Calendar, or anything with
    # local_rd_values, utc_rd_values, or day, month and year methods) is
    # fine in place of the three numbers. DateTime is never loaded here.
    @_ = _from_object(@_) if @_ == 1 && ref $_[0];
    croak "dayofweek() takes three arguments: day, month, year" if @_ != 3;
    my ($day, $month, $year) = @_;

    croak "Day must be a number, not " . _show($day)
        unless defined $day && $day =~ /^[-+]?\d+(?:\.\d+)?$/;
    croak "Month must be an integer from 1 to 12, not " . _show($month)
        unless defined $month && $month =~ /^\+?\d+$/ && $month >= 1 && $month <= 12;
    croak "Year must be an integer, not " . _show($year)
        unless defined $year && $year =~ /^[-+]?\d+$/;

    # When is doomsday this year?
    my $doomsday = Date::Doomsday::doomsday( $year );

    # And when is doomsday this month?

    my @base = ( 0, 0, 7, 4, 9, 6, 11, 8, 5, 10, 7, 12 );
    @base[0,1] = is_leap($year) ? (32,29) : (31,28);

    # And how far after that are we?
    my $on = $day - $base[$month - 1];
    $on = $on % 7;
    
    # So, the day of the week should be doomsday, plus however far on we are
    return ($doomsday + $on) % 7;
} # }}}

my @NAMES = qw( Sunday Monday Tuesday Wednesday Thursday Friday Saturday );

sub dayname {
    my $dow = @_ == 1 && !ref $_[0] ? shift : dayofweek(@_);
    croak "Weekday number must be an integer from 0 to 6, not " . _show($dow)
        unless defined $dow && $dow =~ /^[0-6]$/;
    return $NAMES[$dow];
}

sub _from_object {
    my $object = shift;
    croak "Cannot get a date from " . ref($object)
        . ": it needs local_rd_values, utc_rd_values, or day, month and year methods"
        unless Scalar::Util::blessed($object)
        && ( $object->can('local_rd_values') || $object->can('utc_rd_values')
            || ( $object->can('day') && $object->can('month') && $object->can('year') ) );

    # DateTime and the DateTime::Calendar modules give the local Rata Die
    # day. Use it first: a DateTime::Calendar::Julian object's day and
    # month are Julian, and a zoned DateTime's UTC day may not be its
    # local day.
    for my $method (qw( local_rd_values utc_rd_values )) {
        next unless $object->can($method);
        my ($rd) = $object->$method;
        return _gregorian_from_rd($rd) if defined $rd && $rd =~ /^-?\d+$/;
    }
    return ( $object->day, $object->month, $object->year );
}

# Rata Die day (day 1 is 1 January, 1 AD, proleptic Gregorian) to
# ( day, month, year ). The arithmetic is Howard Hinnant's
# civil_from_days, counted from 1 March of year 0.
sub _gregorian_from_rd {
    my $z   = shift() + 305;
    my $era = _floor_div( $z, 146097 );
    my $doe = $z - $era * 146097;
    my $yoe = int( ( $doe - int( $doe / 1460 ) + int( $doe / 36524 )
            - int( $doe / 146096 ) ) / 365 );
    my $doy = $doe - ( 365 * $yoe + int( $yoe / 4 ) - int( $yoe / 100 ) );
    my $mp  = int( ( 5 * $doy + 2 ) / 153 );
    my $day   = $doy - int( ( 153 * $mp + 2 ) / 5 ) + 1;
    my $month = $mp < 10 ? $mp + 3 : $mp - 9;
    my $year  = $yoe + $era * 400 + ( $month <= 2 ? 1 : 0 );
    return ( $day, $month, $year );
}

sub _floor_div {
    my ( $a, $b ) = @_;
    my $q = int( $a / $b );
    $q-- if $q * $b > $a;
    return $q;
}

# Gregorian leap year rule: every 4th year, except every 100th, except
# every 400th.
sub is_leap {
    my $year = shift;
    return ( ( $year % 4 == 0 && $year % 100 != 0 ) || $year % 400 == 0 ) ? 1 : 0;
}

sub _show {
    my $value = shift;
    return defined $value ? "'$value'" : 'undef';
}

# Number of days in a month. Used by valid_date and by the rhyme modules.
sub days_in_month {
    my ( $month, $year ) = @_;
    return 29 if $month == 2 && is_leap($year);
    return ( 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 )[ $month - 1 ];
}

# True when day/month/year is a real date in the proleptic Gregorian
# calendar.
sub valid_date {
    my ( $day, $month, $year ) = @_;
    return 0 unless @_ == 3;
    return 0 unless defined $day && defined $month && defined $year;
    return 0 unless $day =~ /^\+?\d+$/ && $month =~ /^\+?\d+$/
        && $year =~ /^[-+]?\d+$/;
    return 0 if $month < 1 || $month > 12;
    return 0 if $day < 1 || $day > days_in_month( $month, $year );
    return 1;
}

# The three rhyme modules share this: no arguments means today, otherwise
# a real day, month and year are required.
sub _date_or_today {
    my $caller = shift;
    @_ = _from_object(@_) if @_ == 1 && ref $_[0];
    if ( !@_ ) {
        my ( $d, $m, $y ) = ( localtime(time) )[ 3, 4, 5 ];
        return ( $d, $m + 1, $y + 1900 );
    }
    croak "$caller() takes a day, month and year, or no arguments for today"
        if @_ != 3;
    croak "Not a valid date (day, month, year): "
        . join( ', ', map { _show($_) } @_ )
        unless valid_date(@_);
    return @_;
}

1;

=head1 NAME

Date::DayOfWeek - Determine the day of the week for any date.

=head1 SYNOPSIS

    use Date::DayOfWeek;
    $dow = dayofweek( 25, 10, 1971 );    # dd, mm, yyyy: 1, a Monday

    use Date::DayOfWeek qw( dayname valid_date );
    print dayname( 25, 10, 1971 ), "\n"; # Monday
    print dayname(3), "\n";               # Wednesday
    print "no such day\n" unless valid_date( 30, 2, 2001 );

=head1 DESCRIPTION

Calculates the day of the week for any date in the Gregorian calendar.
Based on the Doomsday algorithm of John Conway. See L<Date::Doomsday> for
what that is.

Dates before the Gregorian calendar began (1582 in the first countries to
adopt it) are worked out as if the calendar had always existed. That is
called the proleptic Gregorian calendar. Year 0 and negative years work too,
with astronomical numbering, so year 0 is 1 BCE and year -1 is 2 BCE. This module
does not do Julian calendar dates. For a date that was written in the Julian
calendar, such as one in England before September 1752, convert it to the
Gregorian calendar first.

A DateTime object works wherever a date is asked for. DateTime itself is
not required, and is never loaded by this module.

=head1 FUNCTIONS

=head2 dayofweek

    $dow = dayofweek( 25, 10, 1971 );
    $dow = dayofweek( 4, 7, 1776 );
    $dow = dayofweek( $datetime );

Takes a day, a month (1 to 12) and a year, and returns the day of the week as
an integer in the range 0..6, with 0 = Sunday, 1 = Monday, and so on to 6 =
Saturday. This function is exported by default.

With one argument, a date object is used in place of the three numbers. The
date is read in this order:

=over 4

=item 1.

C<local_rd_values>, which L<DateTime> and every DateTime::Calendar module
have. This gives the local date, so a DateTime at 10 pm on a Friday in
America/New_York is a Friday, even though it is already Saturday in UTC.
It also gives the right weekday for a L<DateTime::Calendar::Julian> date,
whose C<day> and C<month> are Julian: Julian 14 October 1066 is a
Saturday.

=item 2.

C<utc_rd_values>, for an object that has only that.

=item 3.

C<day>, C<month> and C<year>, taken as a Gregorian date.

=back

The same rules apply to L<Date::DayOfWeek::Birthday>,
L<Date::DayOfWeek::Nails> and L<Date::DayOfWeek::Sneeze>.

The day is not checked against the length of the month. Day 35 of September
gives the weekday of October 5. L<Date::Passover> relies on that, and
passes fractional days too (the fraction is dropped). Use L</valid_date> first
if you want to reject February 30.

=head2 dayname

    $name = dayname( 25, 10, 1971 );    # "Monday"
    $name = dayname( $datetime );
    $name = dayname(3);                 # "Wednesday"

With a date, returns the English name of the weekday. With a single number
from 0 to 6, returns the name for that weekday number. Exported on request.

=head2 lore

=head2 lore_row

=head2 traditions

=head2 tradition_info

=head2 lore_values

=head2 cycles

    use Date::DayOfWeek qw( lore lore_row traditions tradition_info lore_values cycles );
    print lore( 23, 12, 2026, 'wedding' );    # "Wednesday the best day of all"

What a weekday tradition says about a date, and which traditions there
are. These live in L<Date::DayOfWeek::Lore>, which documents them; this
module exports them on request so that one C<use> line is enough.

=head2 valid_date

    valid_date( 29, 2, 2000 );   # 1
    valid_date( 29, 2, 1900 );   # 0, 1900 is not a leap year

Returns 1 if the day, month and year make a real date, and 0 if they do not.
The day must be an integer from 1 to the length of the month. It never dies.
Exported on request.

=head2 days_in_month

    $days = days_in_month( 2, 2100 );    # 28

Takes a month (1 to 12) and a year. Returns the number of days in that month.
Exported on request.

=head2 is_leap

    is_leap(2000);    # 1
    is_leap(1900);    # 0

Returns 1 for a Gregorian leap year and 0 otherwise: every fourth year, except
every hundredth year, except every four hundredth year. So 1600 and 2000 are
leap years, and 1700, 1800, 1900 and 2100 are not. Exported on request.

=head1 THE DATE OBJECT

One date, many questions:

    my $day = Date::DayOfWeek->new( 18, 12, 2026 );
    $day->dayofweek;                  # 5
    $day->dayname;                    # "Friday"
    $day->lore('birthday');           # "Friday's child is loving and giving."
    $day->lore;                       # { birthday => ..., nails => ..., ... }
    $day->traditions;                 # the traditions with something to say
    $day->cycle('weekday');           # "friday"
    $day->cycles;                     # { weekday => 'friday', ... }
    print "$day\n";                   # 2026-12-18

=head2 new

    my $day = Date::DayOfWeek->new( $day, $month, $year );
    my $day = Date::DayOfWeek->new('2026-12-18');
    my $day = Date::DayOfWeek->new($datetime);
    my $day = Date::DayOfWeek->new();                 # today
    my $day = Date::DayOfWeek->new( 23, 12, 2026, hour => 20 );

A day, month and year (in that order, as for L</dayofweek>), a
C<YYYY-MM-DD> date, a date object (read the same way as L</dayofweek>
reads one, so another Date::DayOfWeek works too), or nothing for today.
The date must be real. C<hour> (0 up to 24) is optional; it is passed to
any tradition that splits a day at an hour, unless L</lore> is given an
hour of its own.

=head2 day, month, year, hour

The parts of the date, as numbers. C<hour> is undef unless one was given.

=head2 Methods that ask about the date

C<dayofweek> and C<dayname> work as methods. C<< $day->lore( $name,
%options ) >> is L<Date::DayOfWeek::Lore/lore> for the date; with no name
it is a hash reference of every tradition that has something to say.
C<< $day->lore_row( $name, %options ) >> is L<Date::DayOfWeek::Lore/lore_row>
for the date: the text, then the row's other fields.
C<< $day->traditions >> is the sorted names of those traditions.
C<< $day->cycle($name) >> is the date's position in a cycle, and
C<< $day->cycles >> is a hash reference of its position in every cycle.

The object stringifies to C<YYYY-MM-DD>, with a leading C<-> for years
before year 0.

=head1 ERRORS

These croak, which means the error message names the line of your code that
made the call:

=over 4

=item new() takes a day, month and year, a date object, a YYYY-MM-DD date, or nothing for today, then hour => HOUR

=item Not a valid date (day, month, year): ...

=item new() options come in name => value pairs

=item new() has no option '...'. It takes: hour

=item Hour must be a number from 0 up to 24, not '...'

=back

These come from L</dayofweek> and L</dayname>:

=over 4

=item dayofweek() takes three arguments: day, month, year

You passed too few or too many arguments, or none.

=item Day must be a number, not '...'

The day is undefined or is not a number. Decimals are allowed. C<inf> and
C<nan> are not.

=item Month must be an integer from 1 to 12, not '...'

The month is undefined, is not a whole number, or is outside 1..12. Month
names are not understood.

=item Year must be an integer, not '...'

The year is undefined or is not a whole number. Roman numerals and
exponents such as C<1e3> are not understood.

=item Cannot get a date from ...

You passed one argument that is a reference, but not a date object: it
has no C<local_rd_values> or C<utc_rd_values> method (as DateTime and the
DateTime::Calendar modules have), and not all of C<day>, C<month> and
C<year>.

=item Weekday number must be an integer from 0 to 6, not '...'

L</dayname> was given a single number that is not a weekday number.

=back

=head1 EDGE CASES

Century years: 1600 and 2000 are leap years and 1700, 1800, 1900 and 2100
are not. The tests check that, and check every day from 1580 to 2110 and
the first, middle and last of every month from year -4000 to 12000 against
two independent calculations, and against Python's C<datetime> for years 1
to 9999 when Python is installed.

Before 1583 the answer is proleptic Gregorian. 15 October 1582, the first
day of the Gregorian calendar, was a Friday, and the day before it (which
does not exist in the Gregorian calendar) is a Thursday. Earlier versions of
this module said they worked from 1563, or from 1500 to 2699, and printed a
warning for years before 1583. The answers were never different for the
other years, so the warning is gone.

England and its colonies went from the Julian to the Gregorian calendar in
September 1752. The day after 2 September 1752 (Julian) was 14 September
1752. This module does not know about that. C<dayofweek( 2, 9, 1752 )> is
Saturday and C<dayofweek( 14, 9, 1752 )> is Thursday, which are the weekdays
of those dates in the proleptic Gregorian calendar, and 3 September 1752 is
a Sunday, although no one in England lived through it.

These years are tested one by one. The columns are the leap year flag, the
weekday of doomsday (see L<Date::Doomsday>), and the weekday of 1 January
and 31 December:

    Year   Leap   Doomsday    1 January   31 December
    -1     0      Sunday      Friday      Friday
    0      1      Tuesday     Saturday    Sunday
    1582   0      Sunday      Friday      Friday
    1752   1      Tuesday     Saturday    Sunday
    1900   0      Wednesday   Monday      Monday
    2000   1      Tuesday     Saturday    Sunday
    2100   0      Sunday      Friday      Friday
    9999   0      Sunday      Friday      Friday

Years above 9999 work as well; the tests compare years up to 12000 with two
independent calculations.

=head1 SEE ALSO

L<Date::Doomsday>

L<Date::DayOfWeek::Birthday>, L<Date::DayOfWeek::Nails>, and
L<Date::DayOfWeek::Sneeze>

L<Date::Christmas>

L<Date::Passover>, which uses this module.

L<DateTime>, if you want a full date and time module.

The F<bin/dayofweek> script is installed with this distribution.

The source is at L<https://github.com/rbowen/date-dayofweek>.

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
