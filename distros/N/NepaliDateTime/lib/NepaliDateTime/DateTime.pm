package NepaliDateTime::DateTime;

use v5.30;
use strict;
use warnings;
use utf8;
use Carp qw(croak);
use POSIX qw(floor);
use Time::HiRes ();

use parent 'NepaliDateTime::Date';
use NepaliDateTime::Data qw();

our $VERSION = '0.07';

=encoding utf8

=head1 NAME

NepaliDateTime::DateTime - Zone-aware Bikram Sambat (B.S.) datetime object

=head1 VERSION

This document describes NepaliDateTime::DateTime version 0.07.

=head1 SYNOPSIS

    use NepaliDateTime::DateTime;

    # Now in Nepal Standard Time (UTC+05:45) and UTC (+00:00)
    my $now = NepaliDateTime::DateTime->now();
    my $utc = NepaliDateTime::DateTime->utcnow();

    # Construct (defaults to NST)
    my $dt = NepaliDateTime::DateTime->new(2081, 3, 15, 14, 30, 0);

    # Convert zone in place, preserving the instant (like DateTime)
    my $as_utc = $dt->clone()->set_time_zone('UTC');

    # From Unix timestamp
    my $dt2 = NepaliDateTime::DateTime->from_timestamp(time());
    my $dt2_utc = NepaliDateTime::DateTime->from_timestamp(time(), utc => 1);

    # From AD datetime
    my $dt3 = NepaliDateTime::DateTime->from_ad_datetime(2024, 7, 15, 9, 0, 0);

    # Accessors
    printf "%02d:%02d:%02d\n", $dt->hour, $dt->minute, $dt->second;
    print  $dt->microsecond, "\n";

    # Formatting
    print $dt->isoformat(), "\n";                 # 2081-03-15T14:30:00+05:45
    print $dt->strftime('%Y-%m-%d %H:%M:%S');
    print $dt->strftime_np('%K-%n-%D %h:%l:%s');  # all Devanagari

    # Arithmetic
    my $dt4 = $dt->add_seconds(3600);
    my $dt5 = $dt->add_minutes(90);
    my $dt6 = $dt + 1;   # add 1 day (time and zone preserved)

    # Instant-based interval difference (seconds)
    my $diff = $dt4 - $dt;   # 3600

    # Conversion
    my ($y,$m,$d,$H,$M,$S,$us) = $dt->to_ad_datetime();
    my $epoch = $dt->to_timestamp();

    # Date part
    my $date = $dt->date();

=head1 DESCRIPTION

C<NepaliDateTime::DateTime> extends L<NepaliDateTime::Date> with time
components (C<hour>, C<minute>, C<second>, C<microsecond>) and zone-aware
Nepal Standard Time (C<NST>, C<UTC+05:45>) and C<UTC> (C<+00:00>) handling,
borrowing design ideas from Dave Rolsky's L<DateTime> while keeping runtime
dependencies strictly core-only.

=cut

# ---------------------------------------------------------------------------
# Constructor
# ---------------------------------------------------------------------------

=head1 CONSTRUCTOR

=head2 new

    my $dt = NepaliDateTime::DateTime->new(
        $year, $month, $day, $hour, $minute, $second, $microsecond
    );

Creates a new BS datetime in Nepal Standard Time (C<NST>).  Time components
default to midnight (C<0>).

    my $dt = NepaliDateTime::DateTime->new(2081, 3, 15, 14, 30, 0);
    my $dt = NepaliDateTime::DateTime->new(2081, 3, 15);          # midnight

=cut

sub new {
    my ($class, $year, $month, $day, $hour, $minute, $second, $microsecond) = @_;
    $hour        //= 0;
    $minute      //= 0;
    $second      //= 0;
    $microsecond //= 0;
    _check_time_fields($hour, $minute, $second, $microsecond);
    my $self = $class->SUPER::new($year, $month, $day);
    $self->{hour}        = $hour + 0;
    $self->{minute}      = $minute + 0;
    $self->{second}      = $second + 0;
    $self->{microsecond} = $microsecond + 0;
    $self->{tz}          = 'NST';
    return $self;
}

sub _check_time_fields {
    my ($h, $m, $s, $us) = @_;
    # Fail cleanly on undefined or non-integer values (fractions, non-numeric
    # strings, NaN/Inf).
    my @named = (['hour', $h], ['minute', $m], ['second', $s], ['microsecond', $us]);
    for my $nf (@named) {
        my ($name, $v) = @$nf;
        croak "$name is undefined" unless defined $v;
        croak "$name must be an integer, got '$v'" unless NepaliDateTime::Date::_is_int($v);
    }
    croak "hour must be 0..23, got $h"            unless $h  >= 0 && $h  <= 23;
    croak "minute must be 0..59, got $m"          unless $m  >= 0 && $m  <= 59;
    croak "second must be 0..59, got $s"          unless $s  >= 0 && $s  <= 59;
    croak "microsecond must be 0..999999, got $us" unless $us >= 0 && $us <= 999999;
}

# ---------------------------------------------------------------------------
# Class methods
# ---------------------------------------------------------------------------

=head1 CLASS METHODS

=head2 now

    my $now = NepaliDateTime::DateTime->now();

Returns the current Nepal Standard Time as a C<NepaliDateTime::DateTime>.
The microsecond field is populated from the system clock's sub-second
part via L<Time::HiRes>.

    my $now = NepaliDateTime::DateTime->now();
    print $now->isoformat();   # e.g. 2081-03-15T14:30:00.123456+05:45

=cut

sub now {
    my ($class) = @_;
    return $class->from_timestamp(Time::HiRes::time());
}

=head2 utcnow

    my $utc = NepaliDateTime::DateTime->utcnow();

Returns the current UTC time as a C<NepaliDateTime::DateTime> in the C<UTC>
zone: the wall time is UTC and the object is labelled accordingly
(C<+00:00>).  The microsecond field is populated from the system clock's
sub-second part.  Use L</set_time_zone> to convert it to Nepal time.

    my $utc = NepaliDateTime::DateTime->utcnow();
    print $utc->isoformat();   # e.g. 2081-03-15T08:45:30.500000+00:00

=cut

sub utcnow {
    my ($class) = @_;
    return $class->from_timestamp(Time::HiRes::time(), utc => 1);
}

=head2 from_timestamp

    my $dt = NepaliDateTime::DateTime->from_timestamp($epoch, %opts);

Construct from a Unix timestamp.  Converts to Nepal Standard Time by default.
Fractional seconds are rounded to the nearest microsecond (carrying cleanly
into the next second if needed).

    my $dt = NepaliDateTime::DateTime->from_timestamp(time());

Options:

    utc => 1                 Treat as UTC: wall time is UTC and the
                             object is labelled UTC (+00:00)
    time_zone => 'UTC'|'NST' Same as utc => 1 (or explicitly NST)

=cut

sub from_timestamp {
    my ($class, $epoch, %opts) = @_;
    my $tz = $opts{time_zone} // ($opts{utc} ? 'UTC' : 'NST');
    croak "time_zone must be 'NST' or 'UTC', got '@{[ defined $tz ? $tz : 'undef' ]}'"
        unless defined $tz && ($tz eq 'NST' || $tz eq 'UTC');
    croak "epoch is undefined" unless defined $epoch;
    croak "epoch must be numeric, got '$epoch'"
        unless NepaliDateTime::Date::_is_finite_num($epoch);
    my $offset = $tz eq 'UTC' ? 0 : $NepaliDateTime::Data::NEPAL_UTC_OFFSET;
    # floor() splits negative fractional epochs the same way as positive ones;
    # rounding to nearest microsecond avoids IEEE 754 truncation (e.g. .29 -> 289999)
    # and carries cleanly if rounding hits 1_000_000.
    my $int_epoch = floor($epoch);
    my $us = floor(($epoch - $int_epoch) * 1_000_000 + 0.5);
    if ($us >= 1_000_000) {
        $int_epoch += 1;
        $us -= 1_000_000;
    }
    my @gm = gmtime($int_epoch + $offset);
    my ($ad_y, $ad_m, $ad_d) = ($gm[5]+1900, $gm[4]+1, $gm[3]);
    my ($h, $min, $s)        = ($gm[2], $gm[1], $gm[0]);
    my $bs_date = NepaliDateTime::Date->from_ad($ad_y, $ad_m, $ad_d);
    my $self = $class->new($bs_date->year, $bs_date->month, $bs_date->day, $h, $min, $s, $us);
    $self->{tz} = $tz;
    return $self;
}

=head2 from_ad_datetime

    my $dt = NepaliDateTime::DateTime->from_ad_datetime(
        $year, $month, $day, $hour, $minute, $second, $microsecond
    );

Convert a Gregorian (AD) datetime to a BS C<NepaliDateTime::DateTime> in NST.
Validates the Gregorian date via L<NepaliDateTime::Date/from_ad>.

    my $dt = NepaliDateTime::DateTime->from_ad_datetime(2024, 7, 15, 14, 30, 0);

=cut

sub from_ad_datetime {
    my ($class, $y, $m, $d, $h, $min, $s, $us) = @_;
    $h   //= 0; $min //= 0; $s //= 0; $us //= 0;
    my $bs = NepaliDateTime::Date->from_ad($y, $m, $d);
    return $class->new($bs->year, $bs->month, $bs->day, $h, $min, $s, $us);
}

=head2 combine

    my $dt = NepaliDateTime::DateTime->combine($date, $hour, $minute, $second, $microsecond);

Combine a L<NepaliDateTime::Date> with time components.  If C<$date> is
itself a C<NepaliDateTime::DateTime> and the time arguments are omitted,
its time components and zone label are carried over.

    my $date = NepaliDateTime::Date->new(2081, 3, 15);
    my $dt   = NepaliDateTime::DateTime->combine($date, 14, 30, 0);
    print $dt->isoformat();   # 2081-03-15T14:30:00+05:45

    my $dt2  = NepaliDateTime::DateTime->combine($some_datetime);
        # same wall clock as $some_datetime, same zone

=cut

sub combine {
    my ($class, $date, $hour, $min, $sec, $us) = @_;
    croak "date must be a NepaliDateTime::Date" unless ref $date && $date->isa('NepaliDateTime::Date');
    my $from_dt = $date->isa('NepaliDateTime::DateTime') ? $date : undef;
    $hour //= (defined $from_dt ? $from_dt->{hour}        : 0);
    $min  //= (defined $from_dt ? $from_dt->{minute}      : 0);
    $sec  //= (defined $from_dt ? $from_dt->{second}      : 0);
    $us   //= (defined $from_dt ? $from_dt->{microsecond} : 0);
    my $new = $class->new($date->year, $date->month, $date->day,
                          $hour, $min, $sec, $us);
    # The wall time above is already expressed in the source zone, so the
    # label is copied verbatim (no instant conversion is involved).
    $new->{tz} = $from_dt->{tz} if $from_dt;
    return $new;
}

=head2 strptime

    my $dt = NepaliDateTime::DateTime->strptime($string, $format);

Parse a BS datetime string.

    my $dt = NepaliDateTime::DateTime->strptime('2081-03-15 14:30:00', '%Y-%m-%d %H:%M:%S');

If the format does not contain a year directive, the year defaults to the
minimum supported year (1975), matching L<NepaliDateTime::Date/strptime> and
the Python C<nepali_datetime> behaviour.

Zone directives are supported: C<%z> accepts C<+05:45> / C<+0545> (NST) and
C<+00:00> / C<+0000> / C<Z> (UTC) — any other offset croaks — and C<%Z>
accepts the literal names C<NST> / C<UTC>.  If both C<%z> and C<%Z> are
present and disagree, C<strptime> croaks.  The zone named by the string
becomes the resulting object's zone, so the module's own ISO-8601 output
can be parsed back in one step:

    my $dt = NepaliDateTime::DateTime->strptime('2081-03-15T14:30:00+00:00',
                                                '%Y-%m-%dT%H:%M:%S%z');
    print $dt->isoformat();   # 2081-03-15T14:30:00+00:00

=cut

sub strptime {
    my ($class, $str, $fmt) = @_;
    my %p = NepaliDateTime::Date::_do_strptime($str, $fmt);
    my $y  = $p{Y} // $NepaliDateTime::Data::MINYEAR;
    my $m  = $p{m} // croak "strptime: month not found in '$str' with format '$fmt'";
    my $d  = $p{d} // croak "strptime: day not found in '$str' with format '$fmt'";
    my $h  = $p{H} // 0;
    my $mi = $p{M2} // 0;
    my $s  = $p{S} // 0;
    my $us = 0;
    if (defined $p{f}) {
        my $fs = $p{f};
        $fs .= '0' x (6 - length($fs));
        $us = $fs + 0;
    }
    my $dt = $class->new($y, $m, $d, $h, $mi, $s, $us);
    # %z / %Z label the wall time we just parsed (no conversion: the
    # string's wall time already belongs to that zone).
    $dt->{tz} = $p{zone} if defined $p{zone};
    return $dt;
}

=head2 min

    my $min = NepaliDateTime::DateTime->min();

Minimum supported datetime (BS C<1975-01-01T00:00:00+05:45>).

=cut

sub min {
    my ($class) = @_;
    $class = ref($class) || $class || __PACKAGE__;
    return $class->new($NepaliDateTime::Data::MINYEAR, 1, 1, 0, 0, 0, 0);
}

=head2 max

    my $max = NepaliDateTime::DateTime->max();

Maximum supported datetime (BS C<2100-12-30T23:59:59.999999+05:45>).

=cut

sub max {
    my ($class) = @_;
    $class = ref($class) || $class || __PACKAGE__;
    my $y   = $NepaliDateTime::Data::MAXYEAR;
    my $dim = $NepaliDateTime::Data::DAYS_IN_MONTH{$y}[12];
    return $class->new($y, 12, $dim, 23, 59, 59, 999999);
}

# ---------------------------------------------------------------------------
# Accessors
# ---------------------------------------------------------------------------

=head1 ACCESSORS

=head2 hour

    my $h = $dt->hour();

Returns the hour of the day (0..23).

=head2 minute

    my $m = $dt->minute();

Returns the minute (0..59).

=head2 second

    my $s = $dt->second();

Returns the second (0..59).

=head2 microsecond

    my $us = $dt->microsecond();

Returns the microsecond (0..999999).

=cut

sub hour        { $_[0]{hour}        }
sub minute      { $_[0]{minute}      }
sub second      { $_[0]{second}      }
sub microsecond { $_[0]{microsecond} }

=head2 date

    my $date = $dt->date();

Returns the date part as a L<NepaliDateTime::Date> object.

    my $dt   = NepaliDateTime::DateTime->new(2081, 3, 15, 14, 30, 0);
    my $date = $dt->date();
    print ref($date);          # NepaliDateTime::Date
    print $date->isoformat();  # 2081-03-15

=cut

sub date {
    my ($self) = @_;
    return NepaliDateTime::Date->new($self->{year}, $self->{month}, $self->{day});
}

=head2 time_string

    my $str = $dt->time_string();

Returns the time as C<"HH:MM:SS"> or C<"HH:MM:SS.ffffff"> if microseconds
are non-zero.

    my $dt  = NepaliDateTime::DateTime->new(2081, 3, 15, 14, 30, 45);
    print $dt->time_string();   # 14:30:45
    my $dt2 = NepaliDateTime::DateTime->new(2081, 3, 15, 14, 30, 45, 123456);
    print $dt2->time_string();  # 14:30:45.123456

=cut

sub time_string {
    my ($self) = @_;
    my $s = sprintf('%02d:%02d:%02d', $self->{hour}, $self->{minute}, $self->{second});
    $s .= sprintf('.%06d', $self->{microsecond}) if $self->{microsecond};
    return $s;
}

# ---------------------------------------------------------------------------
# Conversion
# ---------------------------------------------------------------------------

=head1 CONVERSION AND TIME ZONES

=head2 to_ad_datetime

    my ($year, $month, $day, $hour, $minute, $second, $microsecond) = $dt->to_ad_datetime();

Returns C<($year, $month, $day, $hour, $minute, $second, $microsecond)> in
the Gregorian (AD) calendar.  The fields are the wall time in this object's
zone (C<NST> by default, C<UTC> for C<utcnow()>/C<from_timestamp(..., utc =E<gt> 1)>
objects).

    my $dt = NepaliDateTime::DateTime->new(2081, 3, 15, 14, 30, 0);
    my ($y, $m, $d, $h, $mi, $s, $us) = $dt->to_ad_datetime();
    printf "%04d-%02d-%02d %02d:%02d:%02d\n", $y, $m, $d, $h, $mi, $s;

=cut

sub to_ad_datetime {
    my ($self) = @_;
    my ($y, $m, $d) = $self->to_ad();
    return ($y, $m, $d, $self->{hour}, $self->{minute}, $self->{second}, $self->{microsecond});
}

=head2 to_timestamp

    my $epoch = $dt->to_timestamp();

Returns the Unix timestamp (seconds since 1970-01-01 00:00:00 UTC) as a float.
Uses the object's own zone: C<NST> (UTC+05:45) by default, C<UTC> for
C<utcnow()>/C<from_timestamp(..., utc =E<gt> 1)> objects.

=cut

sub to_timestamp {
    my ($self) = @_;
    my ($y, $m, $d) = $self->to_ad();
    # Days since Unix epoch
    my $unix_jdn = NepaliDateTime::Date::_ad_to_jdn(1970, 1, 1);
    my $this_jdn = NepaliDateTime::Date::_ad_to_jdn($y, $m, $d);
    my $days     = $this_jdn - $unix_jdn;
    my $secs     = $days * 86400
                 + $self->{hour}   * 3600
                 + $self->{minute} * 60
                 + $self->{second}
                 - $self->_offset_secs();
    return $secs + $self->{microsecond} / 1_000_000;
}

=head2 utcoffset

    my $seconds = $dt->utcoffset();

Returns the UTC offset of this object in seconds: C<20700> (+05:45) for NST
objects, C<0> for UTC objects.

    print NepaliDateTime::DateTime->now()->utcoffset();   # 20700

=cut

sub utcoffset { $_[0]->_offset_secs() }

=head2 utcoffset_string

    my $offset = $dt->utcoffset_string();

Returns the UTC offset string of this object: C<"+05:45"> (NST) or
C<"+00:00"> (UTC).

    print NepaliDateTime::DateTime->now()->utcoffset_string();     # +05:45
    print NepaliDateTime::DateTime->utcnow()->utcoffset_string();  # +00:00

=cut

sub utcoffset_string {
    my ($self) = @_;
    return $self->{tz} eq 'UTC' ? '+00:00' : '+05:45';
}

=head2 tzname

    my $name = $dt->tzname();

Returns the zone name of this object: C<"NST"> or C<"UTC">.

    print NepaliDateTime::DateTime->now()->tzname();     # NST
    print NepaliDateTime::DateTime->utcnow()->tzname();  # UTC

=cut

sub tzname { $_[0]{tz} }

=head2 time_zone

    my $zone = $dt->time_zone();

Returns the zone of this object: C<'NST'> (default) or C<'UTC'>.

    print NepaliDateTime::DateTime->utcnow()->time_zone();   # UTC

=cut

sub time_zone { $_[0]{tz} }

=head2 is_utc

    my $bool = $dt->is_utc();

Returns true (1) if this object is in the C<UTC> zone, false (0) otherwise.

=cut

sub is_utc { $_[0]{tz} eq 'UTC' ? 1 : 0 }

=head2 set_time_zone

    $dt->set_time_zone($zone);

Converts this datetime to the given zone (C<'NST'> or C<'UTC'>) in place,
preserving the instant (like L<DateTime>'s C<set_time_zone>): the wall fields
shift while the Unix timestamp stays the same.  Returns the object so it can
be chained.  If the shifted wall time falls outside the supported BS range,
the method croaks and leaves C<$dt> unchanged.

    my $now = NepaliDateTime::DateTime->utcnow()->set_time_zone('NST');
    print $now->isoformat();    # same instant, Nepal wall time, +05:45

=cut

sub set_time_zone {
    my ($self, $tz) = @_;
    croak "time_zone must be 'NST' or 'UTC', got '@{[ defined $tz ? $tz : 'undef' ]}'"
        unless defined $tz && ($tz eq 'NST' || $tz eq 'UTC');
    return $self if $tz eq $self->{tz};
    my $new_off  = $tz eq 'UTC' ? 0 : $NepaliDateTime::Data::NEPAL_UTC_OFFSET;
    my $shifted  = $self->add_seconds($new_off - $self->_offset_secs());
    %{$self} = %{$shifted};
    $self->{tz} = $tz;
    return $self;
}

# Internal: this object's UTC offset in seconds
sub _offset_secs {
    my ($self) = @_;
    return $self->{tz} eq 'UTC' ? 0 : $NepaliDateTime::Data::NEPAL_UTC_OFFSET;
}

# ---------------------------------------------------------------------------
# Arithmetic
# ---------------------------------------------------------------------------

=head1 ARITHMETIC

All C<add_*> methods return a new C<NepaliDateTime::DateTime> preserving the
source object's time zone.

=head2 add_seconds

    my $dt2 = $dt->add_seconds($n);

Returns a new datetime C<$n> seconds in the future (negative for past).
Day overflow and underflow are handled automatically.  A fractional C<$n>
is rounded to the nearest microsecond and carried into the microsecond field.

    my $dt2 = $dt->add_seconds(3600);   # +1 hour
    my $dt3 = $dt->add_seconds(-60);    # -1 minute
    my $dt4 = $dt->add_seconds(0.25);   # +250000 microseconds

=cut

sub add_seconds {
    my ($self, $n) = @_;
    croak "add_seconds() requires a numeric argument, got '@{[ defined $n ? $n : 'undef' ]}'"
        unless NepaliDateTime::Date::_is_finite_num($n);
    # Split $n into whole seconds plus rounded microseconds so sub-second
    # deltas avoid IEEE 754 truncation (e.g. 0.29 -> 289999) and carry cleanly.
    my $n_int   = floor($n);
    my $frac_us = floor(($n - $n_int) * 1_000_000 + 0.5);
    my $total_us = $self->{microsecond} + $frac_us;
    $n_int += floor($total_us / 1_000_000);
    my $new_us = $total_us % 1_000_000;   # Perl %: always 0..999999 here

    my $total = $self->{second} + $n_int;
    my $carry_min = floor($total / 60);
    my $new_sec   = $total - $carry_min * 60;
    $new_sec = int($new_sec);

    my $total_min = $self->{minute} + $carry_min;
    my $carry_hr  = floor($total_min / 60);
    my $new_min   = $total_min - $carry_hr * 60;
    $new_min = int($new_min);

    my $total_hr  = $self->{hour} + $carry_hr;
    my $carry_day = floor($total_hr / 24);
    my $new_hr    = $total_hr - $carry_day * 24;
    $new_hr = int($new_hr);

    my $new_date = $self->date()->add_days($carry_day);
    my $new = (ref $self)->new(
        $new_date->year, $new_date->month, $new_date->day,
        $new_hr, $new_min, $new_sec, $new_us
    );
    $new->{tz} = $self->{tz};
    return $new;
}

=head2 add_minutes

    my $dt2 = $dt->add_minutes($n);

Returns a new datetime C<$n> minutes in the future (negative for past).

    my $dt2 = $dt->add_minutes(90);    # +90 minutes

=cut

sub add_minutes {
    my ($self, $n) = @_;
    croak "add_minutes() requires a numeric argument, got '@{[ defined $n ? $n : 'undef' ]}'"
        unless NepaliDateTime::Date::_is_finite_num($n);
    return $self->add_seconds($n * 60);
}

=head2 add_hours

    my $dt2 = $dt->add_hours($n);

Returns a new datetime C<$n> hours in the future (negative for past).

    my $dt2 = $dt->add_hours(5);    # +5 hours

=cut

sub add_hours {
    my ($self, $n) = @_;
    croak "add_hours() requires a numeric argument, got '@{[ defined $n ? $n : 'undef' ]}'"
        unless NepaliDateTime::Date::_is_finite_num($n);
    return $self->add_seconds($n * 3600);
}

=head2 add_days

    my $dt2 = $dt->add_days($n);

Returns a new datetime C<$n> days in the future (negative for past),
preserving the original time-of-day and time zone.

    my $dt2 = $dt->add_days(1);    # tomorrow, same time
    # Operator shorthand:
    my $dt3 = $dt + 1;             # same result

=cut

sub add_days {
    my ($self, $n) = @_;
    my $new_date = $self->date()->add_days($n);
    my $new = (ref $self)->new(
        $new_date->year, $new_date->month, $new_date->day,
        $self->{hour}, $self->{minute}, $self->{second}, $self->{microsecond}
    );
    $new->{tz} = $self->{tz};
    return $new;
}

=head2 add_months

    my $dt2 = $dt->add_months($n);

Returns a new datetime C<$n> months in the future (negative for past),
preserving the time of day and the zone.  As with
L<NepaliDateTime::Date/add_months>, the day is clamped to the last day
of the target month if that month is shorter.

    my $dt2 = $dt->add_months(1);    # one month later, same clock time
    my $dt3 = $dt->add_months(-2);   # two months earlier, same clock time

=cut

sub add_months {
    my ($self, $n) = @_;
    my ($ny, $nm, $nd) = $self->_add_month_target($n);
    # replace() rebuilds through the constructor, so the time fields and
    # the zone label are carried over.
    return $self->replace(year => $ny, month => $nm, day => $nd);
}

=head2 add_years

    my $dt2 = $dt->add_years($n);

Returns a new datetime C<$n> years in the future (negative for past),
preserving the time of day and the zone.  The day is clamped to the
month end if necessary.

    my $dt2 = $dt->add_years(1);    # one year later, same clock time

=cut

sub add_years {
    my ($self, $n) = @_;
    # Validate before the *12 scaling so fractional years are rejected.
    croak "add_years() requires an integer number of years, got '@{[ defined $n ? $n : 'undef' ]}'"
        unless NepaliDateTime::Date::_is_int($n);
    return $self->add_months($n * 12);
}

=head2 replace

    my $dt2 = $dt->replace(%fields);

Returns a copy with specified fields replaced.  Valid keys:
C<year>, C<month>, C<day>, C<hour>, C<minute>, C<second>, C<microsecond>,
and C<time_zone> (C<'NST'> or C<'UTC'>).  Passing C<time_zone> re-labels the
wall clock without shifting the instant (use L</set_time_zone> to convert
the instant).  Croaks on unknown keys.

    my $noon = $dt->replace(hour => 12, minute => 0, second => 0);
    my $dom1 = $dt->replace(day => 1);
    my $utc  = $dt->replace(time_zone => 'UTC');

=cut

my %_VALID_DT_REPLACE_KEYS = map { $_ => 1 }
    qw(year month day hour minute second microsecond time_zone);

sub replace {
    my ($self, %args) = @_;
    for my $k (keys %args) {
        croak "replace(): unknown field '$k'" unless $_VALID_DT_REPLACE_KEYS{$k};
    }
    my $tz = exists $args{time_zone} ? $args{time_zone} : $self->{tz};
    croak "time_zone must be 'NST' or 'UTC', got '@{[ defined $tz ? $tz : 'undef' ]}'"
        unless defined $tz && ($tz eq 'NST' || $tz eq 'UTC');
    my $new = (ref $self)->new(
        $args{year}        // $self->{year},
        $args{month}       // $self->{month},
        $args{day}         // $self->{day},
        $args{hour}        // $self->{hour},
        $args{minute}      // $self->{minute},
        $args{second}      // $self->{second},
        $args{microsecond} // $self->{microsecond},
    );
    $new->{tz} = $tz;
    return $new;
}

# ---------------------------------------------------------------------------
# Operators
# ---------------------------------------------------------------------------

use overload
    '+'   => \&_op_add,
    '-'   => \&_op_sub,
    '=='  => \&_op_eq,
    '!='  => \&_op_ne,
    '<'   => \&_op_lt,
    '<='  => \&_op_le,
    '>'   => \&_op_gt,
    '>='  => \&_op_ge,
    '<=>' => \&_op_cmp,
    '""'  => \&isoformat,
    fallback => 1;

=head1 OVERLOADED OPERATORS

The following operators are overloaded.  Comparisons and subtraction use the
full instant (date + time + microseconds adjusted by UTC offset), so an NST
datetime and the UTC datetime of the same moment compare equal and subtract
to zero.  Mixed comparisons or subtraction with a plain
L<NepaliDateTime::Date> croak.

    $dt + 10         Add 10 days; returns a new datetime (time and zone preserved)
    $dt - 10         Subtract 10 days
    $dt1 - $dt2      Difference in seconds (float, includes microseconds)
    $dt1 == $dt2     Instant equality
    $dt1 != $dt2     Instant inequality
    $dt1 <  $dt2     Instant less-than
    $dt1 <= $dt2     Instant less-than-or-equal
    $dt1 >  $dt2     Instant greater-than
    $dt1 >= $dt2     Instant greater-than-or-equal
    $dt1 <=> $dt2    Instant three-way comparison
    "$dt"            isoformat() string

=cut

sub _total_secs {
    my ($self) = @_;
    # Instant-based (wall time minus this object's UTC offset) so that
    # comparisons and subtraction across zones compare the same instants.
    return $self->toordinal() * 86400
         + $self->{hour}   * 3600
         + $self->{minute} * 60
         + $self->{second}
         - $self->_offset_secs();
}

sub _op_add {
    my ($self, $other, $swap) = @_;
    croak "unsupported operand for +" unless NepaliDateTime::Date::_is_int($other);
    return $self->add_days($other);
}

sub _op_sub {
    my ($self, $other, $swap) = @_;
    if (ref $other && $other->isa('NepaliDateTime::DateTime')) {
        my $diff = ($self->_total_secs - $other->_total_secs)
                 + ($self->{microsecond} - $other->{microsecond}) / 1_000_000;
        return $swap ? -$diff : $diff;
    }
    if (ref $other && $other->isa('NepaliDateTime::Date')) {
        # Mixed date/datetime subtraction is not supported (matching
        # Python, which raises TypeError for the combination).
        croak "cannot subtract a plain NepaliDateTime::Date from a NepaliDateTime::DateTime";
    }
    # integer days
    croak "unsupported operand for -" unless NepaliDateTime::Date::_is_int($other);
    # "number - datetime" has no meaningful result (it used to add days).
    croak "unsupported operand for -: number - NepaliDateTime::DateTime" if $swap;
    return $self->add_days(-$other);
}

sub _cmp_key { ($_[0]->_total_secs, $_[0]{microsecond}) }

sub _check_dt_cmp_operand {
    my ($self, $other) = @_;
    if (ref $other && $other->isa('NepaliDateTime::Date') && !$other->isa('NepaliDateTime::DateTime')) {
        croak "cannot compare a NepaliDateTime::DateTime with a plain NepaliDateTime::Date";
    }
    croak "can only compare NepaliDateTime::DateTime with another NepaliDateTime::DateTime"
        unless ref $other && $other->isa('NepaliDateTime::DateTime');
}

sub _op_cmp {
    my ($self, $other, $swap) = @_;
    _check_dt_cmp_operand($self, $other);
    my @a = $self->_cmp_key;
    my @b = $other->_cmp_key;
    my $cmp = $a[0] <=> $b[0] || $a[1] <=> $b[1];
    return $swap ? -$cmp : $cmp;
}

sub _op_eq { _op_cmp(@_) == 0 }
sub _op_ne { _op_cmp(@_) != 0 }
sub _op_lt { _op_cmp(@_) <  0 }
sub _op_le { _op_cmp(@_) <= 0 }
sub _op_gt { _op_cmp(@_) >  0 }
sub _op_ge { _op_cmp(@_) >= 0 }

# ---------------------------------------------------------------------------
# Formatting
# ---------------------------------------------------------------------------

=head1 FORMATTING

=head2 isoformat

    my $str = $dt->isoformat($sep);

Returns an ISO-8601 string: C<"YYYY-MM-DDThh:mm:ss+05:45"> (or with
microseconds if non-zero).  C<$sep> defaults to C<'T'>.  Objects in the
C<UTC> zone (C<utcnow()>, C<from_timestamp(..., utc =E<gt> 1)>) are labelled
C<+00:00>.

    my $dt = NepaliDateTime::DateTime->new(2081, 3, 15, 14, 30, 0);
    print $dt->isoformat();     # 2081-03-15T14:30:00+05:45
    print $dt->isoformat(' ');  # 2081-03-15 14:30:00+05:45

=cut

sub isoformat {
    my ($self, $sep) = @_;
    $sep //= 'T';
    my $dt = sprintf('%04d-%02d-%02d%s%02d:%02d:%02d',
        $self->{year}, $self->{month}, $self->{day},
        $sep,
        $self->{hour}, $self->{minute}, $self->{second});
    $dt .= sprintf('.%06d', $self->{microsecond}) if $self->{microsecond};
    $dt .= $self->utcoffset_string();
    return $dt;
}

=head2 strftime

    my $str = $dt->strftime($format);

Same directives as L<NepaliDateTime::Date/strftime>, with time directives
(C<%H>, C<%M>, C<%S>, C<%f>, C<%I>, C<%p>, and Devanagari C<%h>, C<%i>,
C<%l>, C<%s>) filled with the actual time, plus:

    %z   UTC offset of this object, e.g. +0545 or +0000
    %Z   zone name of this object, NST or UTC

=cut

sub strftime {
    my ($self, $fmt) = @_;
    return NepaliDateTime::Date::_do_strftime($self, $fmt);
}

=head2 strftime_np

    my $str = $dt->strftime_np($format);

Convenience alias for L</strftime>, reminding callers to use Devanagari
format codes (C<%K>, C<%n>, C<%D>, C<%h>, C<%l>, C<%s>).

=cut

sub strftime_np { goto &strftime }

=head2 ctime

    my $str = $dt->ctime();

Returns a C<ctime>-style string: C<"Sat Asa 15 14:30:00 2081">.

=cut

sub ctime {
    my ($self) = @_;
    return sprintf('%s %s %2d %02d:%02d:%02d %04d',
        $NepaliDateTime::Data::WDAY_ABBR[$self->weekday()],
        $NepaliDateTime::Data::MONTH_ABBR[$self->{month}],
        $self->{day},
        $self->{hour}, $self->{minute}, $self->{second},
        $self->{year},
    );
}

=head2 format_devanagari

    my $str = $dt->format_devanagari();

Returns a full Devanagari datetime string.

    binmode STDOUT, ':utf8';
    my $dt = NepaliDateTime::DateTime->new(2081, 3, 15, 14, 30, 0);
    print $dt->format_devanagari();   # "२०८१ असार १५, शनिबार १४:३०:००"

=cut

sub format_devanagari {
    my ($self) = @_;
    my $date_part = $self->NepaliDateTime::Date::format_devanagari();
    my $h  = NepaliDateTime::Date::_to_np(sprintf('%02d', $self->{hour}));
    my $m  = NepaliDateTime::Date::_to_np(sprintf('%02d', $self->{minute}));
    my $s  = NepaliDateTime::Date::_to_np(sprintf('%02d', $self->{second}));
    return "$date_part $h:$m:$s";
}

=head2 clone

    my $dt2 = $dt->clone();

Returns a copy of this datetime object (preserving time and time zone).

    my $dt2 = $dt->clone();
    # $dt == $dt2 is true; refaddr($dt) != refaddr($dt2)

=cut

sub clone {
    my ($self) = @_;
    my $new = (ref $self)->new(
        $self->{year}, $self->{month}, $self->{day},
        $self->{hour}, $self->{minute}, $self->{second}, $self->{microsecond}
    );
    $new->{tz} = $self->{tz};
    return $new;
}

1;

=head1 SEE ALSO

L<NepaliDateTime::Date>, L<NepaliDateTime>, L<DateTime>

=head1 AUTHOR

Dr Suman Khanal <suman81765@gmail.com>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Dr Suman Khanal.

This is free software, licensed under the MIT (X11) License.
The full text of the license can be found in the F<LICENSE> file included
with this distribution.

=cut
