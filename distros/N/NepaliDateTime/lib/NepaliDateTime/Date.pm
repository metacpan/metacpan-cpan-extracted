package NepaliDateTime::Date;

use v5.30;
use strict;
use warnings;
use utf8;
use Carp qw(croak);
use POSIX qw(floor);
use Scalar::Util qw(looks_like_number);

use NepaliDateTime::Data qw();

our $VERSION = '0.07';

=encoding utf8

=head1 NAME

NepaliDateTime::Date - Bikram Sambat (B.S.) date object

=head1 VERSION

This document describes NepaliDateTime::Date version 0.07.

=head1 SYNOPSIS

    use NepaliDateTime::Date;

    # Construction (2081-03-15 = 15 Asar 2081, Saturday)
    my $d = NepaliDateTime::Date->new(2081, 3, 15);

    # Today in BS
    my $today = NepaliDateTime::Date->today();

    # From AD date
    my $bs = NepaliDateTime::Date->from_ad(2024, 7, 15);

    # Convert to AD
    my ($y, $m, $day) = $bs->to_ad();

    # From ordinal (days since BS 1975-01-01)
    my $d2 = NepaliDateTime::Date->from_ordinal(1);

    # Arithmetic
    my $d3 = $d->add_days(10);
    my $d4 = $d->add_months(3);
    my $d5 = $d->add_years(1);
    my $diff = $d3 - $d;   # integer days

    # Comparison
    print "equal\n" if $d == $d2;
    print "later\n" if $d3 > $d;

    # Formatting
    print $d->isoformat(), "\n";       # 2081-03-15
    print $d->strftime('%B %Y'), "\n"; # Asar 2081
    print $d->format_devanagari(), "\n";

    # Weekday info
    print $d->weekday(), "\n";         # 6 (0=Sun .. 6=Sat)
    print $d->day_name(), "\n";        # "Saturday"
    print $d->day_name_np(), "\n";     # "शनिबार"

    # Month info
    print $d->month_name(), "\n";      # "Asar"
    print $d->days_in_month(), "\n";   # 31
    print $d->days_in_year(), "\n";    # 366

    # Nepal fiscal year (Shrawan 1 - Ashadh end)
    my ($fy_start, $fy_end) = $d->fiscal_year();  # (2080, 2081)
    my $fq = $d->fiscal_quarter();                # 4

    # Calendar quarter (Q1=Bai-Asa, Q2=Shr-Asw, Q3=Kar-Pou, Q4=Mag-Cha)
    print $d->quarter(), "\n";         # 1

    # Date-range list
    my @dates = NepaliDateTime::Date->date_range($start, $end);

    # Print a calendar for this month
    $d->print_calendar();

=head1 DESCRIPTION

C<NepaliDateTime::Date> represents a date in the Bikram Sambat (B.S.)
calendar.

Supported range: BS C<1975-01-01> (AD C<1918-04-13>) to BS C<2100-12-30>
(AD C<2044-04-12>).

=cut

# ---------------------------------------------------------------------------
# Internal helpers
# ---------------------------------------------------------------------------

# days_before_year(year) – total BS days from epoch before 1st of Baisakh in year
sub _days_before_year {
    my ($year) = @_;
    my $D = \@NepaliDateTime::Data::DAYS_BEFORE_YEAR;
    return $D->[$year - $NepaliDateTime::Data::MINYEAR];
}

# days_before_month(year, month) – days in year before month 1
sub _days_before_month {
    my ($year, $month) = @_;
    return $NepaliDateTime::Data::CUMUL{$year}[$month - 1];
}

# ymd_to_ordinal(y,m,d) – ordinal where 1975-01-01 = 1
sub _ymd_to_ordinal {
    my ($year, $month, $day) = @_;
    return _days_before_year($year) + _days_before_month($year, $month) + $day;
}

# ordinal_to_ymd(n) – inverse
sub _ordinal_to_ymd {
    my ($n) = @_;
    # binary search for year
    my $D = \@NepaliDateTime::Data::DAYS_BEFORE_YEAR;
    my $lo = 0; my $hi = $#$D;
    while ($lo < $hi - 1) {
        my $mid = int(($lo + $hi) / 2);
        if ($D->[$mid] < $n) { $lo = $mid; }
        else                  { $hi = $mid; }
    }
    my $year = $NepaliDateTime::Data::MINYEAR + $lo;
    my $rem  = $n - $D->[$lo];

    # binary search for month
    my $cum = $NepaliDateTime::Data::CUMUL{$year};
    my $mlo = 0; my $mhi = 12;
    while ($mlo < $mhi - 1) {
        my $mm = int(($mlo + $mhi) / 2);
        if ($cum->[$mm] < $rem) { $mlo = $mm; }
        else                    { $mhi = $mm; }
    }
    my $month = $mlo + 1;
    my $day   = $rem - $cum->[$mlo];
    return ($year, $month, $day);
}

sub _is_finite_num {
    my ($v) = @_;
    return 0 unless defined $v && !ref $v && looks_like_number($v);
    return 0 if $v != $v;               # NaN
    return 0 if abs($v) == 9**9**9;     # Inf / -Inf
    return 1;
}

sub _is_int {
    my ($v) = @_;
    return _is_finite_num($v) && $v == int($v);
}

# _check_fields(year, month, day) – validate and die if out of range
sub _check_fields {
    my ($year, $month, $day) = @_;
    # Fail cleanly on undefined or non-integer values instead of letting the
    # range comparisons below emit warnings or silently truncate fractions.
    my @named = (['year', $year], ['month', $month], ['day', $day]);
    for my $nf (@named) {
        my ($name, $v) = @$nf;
        croak "$name is undefined" unless defined $v;
        croak "$name must be an integer, got '$v'" unless _is_int($v);
    }
    croak "year must be in $NepaliDateTime::Data::MINYEAR..$NepaliDateTime::Data::MAXYEAR, got $year"
        unless $year >= $NepaliDateTime::Data::MINYEAR && $year <= $NepaliDateTime::Data::MAXYEAR;
    croak "month must be in 1..12, got $month"
        unless $month >= 1 && $month <= 12;
    my $dim = $NepaliDateTime::Data::DAYS_IN_MONTH{$year}[$month];
    croak "day must be in 1..$dim for $year-$month, got $day"
        unless $day >= 1 && $day <= $dim;
}

# _ad_to_julian(y,m,d) – Julian Day Number from a proleptic Gregorian date
sub _ad_to_jdn {
    my ($y, $m, $d) = @_;
    return int((1461 * ($y + 4800 + int(($m - 14)/12))) / 4)
         + int((367  * ($m - 2  - 12*int(($m - 14)/12))) / 12)
         - int((3 * int(($y + 4900 + int(($m - 14)/12)) / 100)) / 4)
         + $d - 32075;
}

sub _jdn_to_ad {
    my ($jdn) = @_;
    my $l  = $jdn + 68569;
    my $n  = int((4 * $l) / 146097);
    $l  = $l - int((146097 * $n + 3) / 4);
    my $i  = int((4000 * ($l + 1)) / 1461001);
    $l  = $l - int((1461 * $i) / 4) + 31;
    my $j  = int((80 * $l) / 2447);
    my $d  = $l - int((2447 * $j) / 80);
    $l  = int($j / 11);
    my $m  = $j + 2 - 12 * $l;
    my $y  = 100 * ($n - 49) + $i + $l;
    return ($y, $m, $d);
}

# Reference AD anchor as Julian Day Number
my $_REF_JDN = _ad_to_jdn(@NepaliDateTime::Data::REFERENCE_DATE_AD);

# ---------------------------------------------------------------------------
# Constructor
# ---------------------------------------------------------------------------

=head1 CONSTRUCTOR

=head2 new

    my $d = NepaliDateTime::Date->new($year, $month, $day);

Creates a new BS date.  Croaks if the date is outside the supported range
(BS 1975-01-01 to BS 2100-12-30) or if C<$month>/C<$day> are out of range
for the given year.

    my $d = NepaliDateTime::Date->new(2081, 3, 15);  # BS 2081-03-15 (Asar 15)
    print $d->isoformat();   # 2081-03-15

=cut

sub new {
    my ($class, $year, $month, $day) = @_;
    _check_fields($year, $month, $day);
    return bless { year => $year + 0, month => $month + 0, day => $day + 0 }, $class;
}

# ---------------------------------------------------------------------------
# Class methods / alternate constructors
# ---------------------------------------------------------------------------

=head1 CLASS METHODS

=head2 today

    my $today = NepaliDateTime::Date->today();

Returns today's date in BS (using Nepal Standard Time UTC+05:45).

    my $today = NepaliDateTime::Date->today();
    printf "Today is %s (%s)\n", $today->isoformat(), $today->day_name();

=cut

sub today {
    my ($class) = @_;
    my $epoch = time() + $NepaliDateTime::Data::NEPAL_UTC_OFFSET;
    my @gm = gmtime($epoch);
    my ($ad_y, $ad_m, $ad_d) = ($gm[5]+1900, $gm[4]+1, $gm[3]);
    return $class->from_ad($ad_y, $ad_m, $ad_d);
}

=head2 from_ad

    my $bs = NepaliDateTime::Date->from_ad($year, $month, $day);

Convert a Gregorian (AD) date to BS.  Validates that C<($year, $month, $day)>
is a real Gregorian calendar date (rejecting e.g. Feb 29 in a non-leap year
or Feb 30) and falls within the supported BS range.

    my $bs = NepaliDateTime::Date->from_ad(2024, 7, 15);  # BS 2081-03-31

=cut

sub from_ad {
    my ($class, $y, $m, $d) = @_;
    for my $nf (['year', $y], ['month', $m], ['day', $d]) {
        my ($name, $v) = @$nf;
        croak "AD $name is undefined" unless defined $v;
        croak "AD $name must be an integer, got '$v'" unless _is_int($v);
    }
    croak "Invalid AD date $y-$m-$d" unless $m >= 1 && $m <= 12 && $d >= 1 && $d <= 31;
    my $jdn  = _ad_to_jdn($y, $m, $d);
    my ($ry, $rm, $rd) = _jdn_to_ad($jdn);
    croak "Invalid AD date $y-$m-$d" unless $ry == $y && $rm == $m && $rd == $d;
    my $diff = $jdn - $_REF_JDN;   # days since BS 1975-01-01
    my $ord  = $diff + 1;           # ordinal (1975-01-01 = 1)
    croak "AD date $y-$m-$d is before the supported BS range"
        if $ord < 1;
    croak "AD date $y-$m-$d is after the supported BS range"
        if $ord > $NepaliDateTime::Data::MAXORDINAL;
    my ($by, $bm, $bd) = _ordinal_to_ymd($ord);
    return $class->new($by, $bm, $bd);
}

=head2 from_ordinal

    my $d = NepaliDateTime::Date->from_ordinal($n);

Construct a date from its BS ordinal (BS 1975-01-01 == 1).

    my $d = NepaliDateTime::Date->from_ordinal(1);   # BS 1975-01-01
    my $d = NepaliDateTime::Date->from_ordinal(42);  # BS 1975-02-11

=cut

sub from_ordinal {
    my ($class, $n) = @_;
    croak "ordinal is undefined" unless defined $n;
    croak "ordinal must be an integer, got '$n'" unless _is_int($n);
    croak "ordinal $n out of range 1..$NepaliDateTime::Data::MAXORDINAL"
        unless $n >= 1 && $n <= $NepaliDateTime::Data::MAXORDINAL;
    my ($y, $m, $d) = _ordinal_to_ymd($n);
    return $class->new($y, $m, $d);
}

=head2 from_timestamp

    my $d = NepaliDateTime::Date->from_timestamp($epoch);

Construct a BS date from a Unix timestamp (seconds since 1970-01-01 UTC),
converting to Nepal Standard Time (UTC+05:45) before the date is determined.

    my $d = NepaliDateTime::Date->from_timestamp(time());  # today in BS

=cut

sub from_timestamp {
    my ($class, $t) = @_;
    croak "timestamp is undefined" unless defined $t;
    croak "timestamp must be numeric, got '$t'" unless _is_finite_num($t);
    # floor() so a fractional epoch resolves to the same second the
    # DateTime class computes (int() truncates toward zero and used to
    # move negative fractional timestamps one second early).
    my $epoch = floor($t) + $NepaliDateTime::Data::NEPAL_UTC_OFFSET;
    my @gm = gmtime($epoch);
    return $class->from_ad($gm[5]+1900, $gm[4]+1, $gm[3]);
}

=head2 from_iso

    my $d = NepaliDateTime::Date->from_iso($string);

Parse an ISO-8601 BS date string C<"YYYY-MM-DD">.
Croaks if the string is malformed or the date is out of range.

    my $d = NepaliDateTime::Date->from_iso('2081-03-15');
    print $d->month_name();   # Asar

=cut

sub from_iso {
    my ($class, $str) = @_;
    croak "ISO date string is undefined" unless defined $str;
    $str =~ /\A(\d{4})-(\d{2})-(\d{2})\z/
        or croak "Invalid ISO date string '$str' (expected YYYY-MM-DD)";
    return $class->new($1+0, $2+0, $3+0);
}

=head2 date_range

    my @dates = NepaliDateTime::Date->date_range($start_date, $end_date);

Returns a list of all C<NepaliDateTime::Date> objects from C<$start_date> up
to and including C<$end_date>.  Both arguments must be C<NepaliDateTime::Date>
objects.

    my @week = NepaliDateTime::Date->date_range($start, $end);

=cut

sub date_range {
    my ($class, $start, $end) = @_;
    croak "start must be a NepaliDateTime::Date" unless ref $start && $start->isa('NepaliDateTime::Date');
    croak "end must be a NepaliDateTime::Date"   unless ref $end   && $end->isa('NepaliDateTime::Date');
    my $s = $start->toordinal();
    my $e = $end->toordinal();
    croak "start must be <= end" if $s > $e;
    return map { $class->from_ordinal($_) } $s .. $e;
}

=head2 min

    my $min = NepaliDateTime::Date->min();

Returns the minimum supported date (BS 1975-01-01).

=cut

sub min {
    my ($class) = @_;
    $class = ref($class) || $class || __PACKAGE__;
    return $class->new($NepaliDateTime::Data::MINYEAR, 1, 1);
}

=head2 max

    my $max = NepaliDateTime::Date->max();

Returns the maximum supported date (BS 2100-12-30).

=cut

sub max {
    my ($class) = @_;
    $class = ref($class) || $class || __PACKAGE__;
    return $class->new(
        $NepaliDateTime::Data::MAXYEAR, 12,
        $NepaliDateTime::Data::DAYS_IN_MONTH{$NepaliDateTime::Data::MAXYEAR}[12]
    );
}

# ---------------------------------------------------------------------------
# Accessors
# ---------------------------------------------------------------------------

=head1 ACCESSORS

=head2 year

    my $y = $d->year();

Returns the BS year (1975..2100).

=head2 month

    my $m = $d->month();

Returns the BS month number (1..12).

=head2 day

    my $day = $d->day();

Returns the BS day of the month (1..32).

=cut

sub year  { $_[0]{year}  }
sub month { $_[0]{month} }
sub day   { $_[0]{day}   }

# ---------------------------------------------------------------------------
# Conversion
# ---------------------------------------------------------------------------

=head1 CONVERSION METHODS

=head2 to_ad

    my ($year, $month, $day) = $d->to_ad();

Returns C<($year, $month, $day)> in the Gregorian (AD) calendar.

=cut

sub to_ad {
    my ($self) = @_;
    my $ord = $self->toordinal();     # 1975-01-01 = 1
    my $jdn = $_REF_JDN + ($ord - 1);
    return _jdn_to_ad($jdn);
}

=head2 to_ad_string

    my $ad_str = $d->to_ad_string();

Returns the AD date as C<"YYYY-MM-DD">.

=cut

sub to_ad_string {
    my ($self) = @_;
    my ($y, $m, $d) = $self->to_ad();
    return sprintf('%04d-%02d-%02d', $y, $m, $d);
}

=head2 toordinal

    my $ord = $d->toordinal();

Returns the BS ordinal: BS 1975-01-01 = 1.

=cut

sub toordinal {
    my ($self) = @_;
    return _ymd_to_ordinal($self->{year}, $self->{month}, $self->{day});
}

=head2 to_timestamp

    my $epoch = $d->to_timestamp();

Returns the Unix timestamp (seconds since 1970-01-01 00:00:00 UTC) for
midnight (00:00:00) of this date in Nepal Standard Time (UTC+05:45).

=cut

sub to_timestamp {
    my ($self) = @_;
    my ($y, $m, $d) = $self->to_ad();
    # Days since Unix epoch (1970-01-01)
    my $unix_jdn  = _ad_to_jdn(1970, 1, 1);
    my $this_jdn  = _ad_to_jdn($y, $m, $d);
    my $days      = $this_jdn - $unix_jdn;
    # Midnight Nepal time = epoch - offset (since Nepal is ahead of UTC)
    return $days * 86400 - $NepaliDateTime::Data::NEPAL_UTC_OFFSET;
}

# ---------------------------------------------------------------------------
# Date attributes
# ---------------------------------------------------------------------------

=head1 DATE ATTRIBUTES

=head2 weekday

    my $w = $d->weekday();

Day of the week: 0=Sunday, 1=Monday, ..., 6=Saturday.

(Note: this follows the Python C<nepali_datetime> convention where Sunday=0,
unlike Python's standard C<datetime> where Monday=0.)

=cut

sub weekday {
    my ($self) = @_;
    return ($self->toordinal() + 5) % 7;
}

=head2 weekday_iso

    my $w_iso = $d->weekday_iso();

ISO weekday: 1=Monday ... 7=Sunday.

=cut

sub weekday_iso {
    my ($self) = @_;
    my $w = $self->weekday();   # 0=Sun, 1=Mon, ..., 6=Sat
    # Map: Sun=0→7, Mon=1→1, ..., Sat=6→6
    return $w == 0 ? 7 : $w;
}

=head2 day_name

    my $name = $d->day_name();

Full English weekday name, e.g. C<"Saturday">.

    print NepaliDateTime::Date->new(2081, 3, 15)->day_name();   # Saturday

=cut

sub day_name {
    my ($self) = @_;
    return $NepaliDateTime::Data::WDAY_FULL[$self->weekday()];
}

=head2 day_name_abbr

    my $abbr = $d->day_name_abbr();

Abbreviated English weekday name, e.g. C<"Sat">.

    print NepaliDateTime::Date->new(2081, 3, 15)->day_name_abbr();   # Sat

=cut

sub day_name_abbr {
    my ($self) = @_;
    return $NepaliDateTime::Data::WDAY_ABBR[$self->weekday()];
}

=head2 day_name_np

    my $name_np = $d->day_name_np();

Weekday name in Nepali (Devanagari).

    binmode STDOUT, ':utf8';
    print NepaliDateTime::Date->new(2081, 3, 15)->day_name_np();   # शनिबार

=cut

sub day_name_np {
    my ($self) = @_;
    return $NepaliDateTime::Data::WDAY_NP[$self->weekday()];
}

=head2 month_name

    my $name = $d->month_name();

Full English month name, e.g. C<"Asar">.

    print NepaliDateTime::Date->new(2081, 3, 15)->month_name();   # Asar

=cut

sub month_name {
    my ($self) = @_;
    return $NepaliDateTime::Data::MONTH_FULL[$self->{month}];
}

=head2 month_name_abbr

    my $abbr = $d->month_name_abbr();

Abbreviated English month name, e.g. C<"Asa">.

    print NepaliDateTime::Date->new(2081, 3, 15)->month_name_abbr();   # Asa

=cut

sub month_name_abbr {
    my ($self) = @_;
    return $NepaliDateTime::Data::MONTH_ABBR[$self->{month}];
}

=head2 month_name_np

    my $name_np = $d->month_name_np();

Month name in Nepali (Devanagari).

    binmode STDOUT, ':utf8';
    print NepaliDateTime::Date->new(2081, 3, 15)->month_name_np();   # असार

=cut

sub month_name_np {
    my ($self) = @_;
    return $NepaliDateTime::Data::MONTH_NP[$self->{month}];
}

=head2 days_in_month

    my $dim = $d->days_in_month();

Number of days in the current month.

    my $d = NepaliDateTime::Date->new(2081, 2, 1);
    print $d->days_in_month();   # 32 (Jestha 2081 has 32 days)

=cut

sub days_in_month {
    my ($self) = @_;
    return $NepaliDateTime::Data::DAYS_IN_MONTH{$self->{year}}[$self->{month}];
}

=head2 days_in_year

    my $diy = $d->days_in_year();

Total number of days in the current BS year.

    my $d = NepaliDateTime::Date->new(2081, 1, 1);
    print $d->days_in_year();   # 366

=cut

sub days_in_year {
    my ($self) = @_;
    return _days_in_year($self->{year});
}

sub _days_in_year {
    my ($year) = @_;
    my $cum = $NepaliDateTime::Data::CUMUL{$year};
    return $cum->[12];
}

=head2 day_of_year

    my $doy = $d->day_of_year();

Day number within the year (1-based).

    my $d = NepaliDateTime::Date->new(2081, 1, 1);
    print $d->day_of_year();   # 1
    $d = NepaliDateTime::Date->new(2081, 3, 15);
    print $d->day_of_year();   # 78 (31 + 32 + 15)

=cut

sub day_of_year {
    my ($self) = @_;
    return _days_before_month($self->{year}, $self->{month}) + $self->{day};
}

=head2 week_of_year

    my $woy = $d->week_of_year();

Week number within the year (1-based, week starts on Sunday).

    my $d = NepaliDateTime::Date->new(2081, 1, 1);
    print $d->week_of_year();   # 1

=cut

sub week_of_year {
    my ($self) = @_;
    my $jan1_wday = NepaliDateTime::Date->new($self->{year}, 1, 1)->weekday(); # 0=Sun
    my $doy = $self->day_of_year();
    return int(($doy + $jan1_wday - 1) / 7) + 1;
}

=head2 quarter

    my $q = $d->quarter();

Calendar quarter (1..4):

    Q1: Baishakh - Asar    (months 1-3)
    Q2: Shrawan  - Aswin   (months 4-6)
    Q3: Kartik   - Poush   (months 7-9)
    Q4: Magh     - Chaitra (months 10-12)

=cut

sub quarter {
    my ($self) = @_;
    return int(($self->{month} - 1) / 3) + 1;
}

=head2 fiscal_year

    my ($fy_start, $fy_end) = $d->fiscal_year();

Returns C<($fy_start_year, $fy_end_year)> for Nepal's fiscal year.

Nepal's fiscal year runs from 1 Shrawan (month 4) to the last day of Ashadh
(month 3) of the next year.

    my ($fy_s, $fy_e) = $date->fiscal_year();
    # e.g. for a date in 2081, month 6 -> (2081, 2082)
    # e.g. for a date in 2081, month 2 -> (2080, 2081)

=cut

sub fiscal_year {
    my ($self) = @_;
    my $m = $self->{month};
    my $y = $self->{year};
    if ($m >= 4) {
        return ($y, $y + 1);
    } else {
        return ($y - 1, $y);
    }
}

=head2 fiscal_quarter

    my $fq = $d->fiscal_quarter();

Returns the quarter (1..4) within Nepal's fiscal year (1 Shrawan to the
end of Ashadh):

    FQ1: Shrawan  - Aswin   (months 4-6)
    FQ2: Kartik   - Poush   (months 7-9)
    FQ3: Magh     - Chaitra (months 10-12)
    FQ4: Baishakh - Ashadh  (months 1-3 of the following BS year)

=cut

sub fiscal_quarter {
    my ($self) = @_;
    my $m = $self->{month};
    if ($m >= 4 && $m <= 6)  { return 1; }
    if ($m >= 7 && $m <= 9)  { return 2; }
    if ($m >= 10)             { return 3; }
    return 4;   # months 1,2,3
}

=head2 is_weekend

    my $bool = $d->is_weekend($include_friday);

Returns true (1) if the day is Saturday (the Nepal weekend day).
Friday is a half-day in Nepal; returns 0 for Friday unless
C<$include_friday> is true.

    my $d = NepaliDateTime::Date->new(2081, 3, 15);
    print $d->is_weekend();                      # 1 (Saturday)
    my $fri = NepaliDateTime::Date->new(2081, 3, 14);
    print $fri->is_weekend();                    # 0 (Friday)
    print $fri->is_weekend(1);                   # 1 (include_friday)

=cut

sub is_weekend {
    my ($self, $include_friday) = @_;
    my $w = $self->weekday();   # 0=Sun..6=Sat
    return 1 if $w == 6;       # Saturday always weekend
    return 1 if $include_friday && $w == 5;
    return 0;
}

=head2 is_holiday

    my $bool = $d->is_holiday();

Placeholder: returns 0.  Override in a subclass or supply a holiday list.

=cut

sub is_holiday { 0 }

# ---------------------------------------------------------------------------
# Arithmetic
# ---------------------------------------------------------------------------

=head1 ARITHMETIC

=head2 add_days

    my $d2 = $d->add_days($n);

Returns a new date C<$n> days in the future (or past for negative C<$n>).

    my $d  = NepaliDateTime::Date->new(2081, 3, 15);
    my $d2 = $d->add_days(10);    # 2081-03-25
    my $d3 = $d->add_days(-10);   # 2081-03-05
    # Operator shorthand:
    my $d4 = $d + 10;             # 2081-03-25

=cut

sub add_days {
    my ($self, $n) = @_;
    croak "add_days() requires an integer number of days, got '@{[ defined $n ? $n : 'undef' ]}'"
        unless _is_int($n);
    my $ord = $self->toordinal() + $n;
    croak "Result out of supported BS range" if $ord < 1 || $ord > $NepaliDateTime::Data::MAXORDINAL;
    # Use (ref $self) so that calling add_days on a NepaliDateTime::DateTime
    # subclass returns the correct subclass, not a bare Date object.
    return (ref $self)->from_ordinal($ord);
}

# _add_month_target($n) – shared by Date::add_months and
# NepaliDateTime::DateTime::add_months.  Returns the target
# ($year, $month, $day) after clamping the day to the target month's end,
# or dies if the result leaves the supported range or $n is not an integer.
sub _add_month_target {
    my ($self, $n) = @_;
    croak "add_months() requires an integer number of months, got '@{[ defined $n ? $n : 'undef' ]}'"
        unless _is_int($n);
    my $total_months = ($self->{year} - $NepaliDateTime::Data::MINYEAR) * 12 + ($self->{month} - 1) + $n;
    croak "Result out of supported BS range" if $total_months < 0;
    my $ny = $NepaliDateTime::Data::MINYEAR + int($total_months / 12);
    my $nm = ($total_months % 12) + 1;
    croak "Result out of supported BS range" if $ny > $NepaliDateTime::Data::MAXYEAR;
    my $dim = $NepaliDateTime::Data::DAYS_IN_MONTH{$ny}[$nm];
    my $nd  = $self->{day} > $dim ? $dim : $self->{day};
    return ($ny, $nm, $nd);
}

=head2 add_months

    my $d2 = $d->add_months($n);

Returns a new date C<$n> months in the future (negative for past).

If the resulting month has fewer days than the current day, the day is clamped
to the last day of that month.

    my $d  = NepaliDateTime::Date->new(2081, 3, 15);
    my $d2 = $d->add_months(3);    # 2081-06-15
    my $d3 = $d->add_months(-1);   # 2081-02-15

=cut

sub add_months {
    my ($self, $n) = @_;
    my ($ny, $nm, $nd) = $self->_add_month_target($n);
    # Use (ref $self) so that a subclass constructor is honoured.
    # (NepaliDateTime::DateTime overrides add_months to preserve the
    # time of day and the zone; see DateTime.pm.)
    return (ref $self)->new($ny, $nm, $nd);
}

=head2 add_years

    my $d2 = $d->add_years($n);

Returns a new date C<$n> years in the future (negative for past).  Day is
clamped to month end if necessary.

    my $d  = NepaliDateTime::Date->new(2081, 3, 15);
    my $d2 = $d->add_years(1);    # 2082-03-15
    my $d3 = $d->add_years(-1);   # 2080-03-15

=cut

sub add_years {
    my ($self, $n) = @_;
    # Validate before the *12 scaling so fractional years (0.5 -> 6
    # months) are rejected instead of silently working.
    croak "add_years() requires an integer number of years, got '@{[ defined $n ? $n : 'undef' ]}'"
        unless _is_int($n);
    return $self->add_months($n * 12);
}

=head2 month_start

    my $first = $d->month_start();

Returns the first day of the current month.

    my $d = NepaliDateTime::Date->new(2081, 3, 15);
    print $d->month_start();   # 2081-03-01

=cut

sub month_start {
    my ($self) = @_;
    return NepaliDateTime::Date->new($self->{year}, $self->{month}, 1);
}

=head2 month_end

    my $last = $d->month_end();

Returns the last day of the current month.

    my $d = NepaliDateTime::Date->new(2081, 3, 15);
    print $d->month_end();   # 2081-03-31 (Asar 2081 has 31 days)

=cut

sub month_end {
    my ($self) = @_;
    my $dim = $NepaliDateTime::Data::DAYS_IN_MONTH{$self->{year}}[$self->{month}];
    return NepaliDateTime::Date->new($self->{year}, $self->{month}, $dim);
}

=head2 year_start

    my $first = $d->year_start();

Returns 1 Baishakh of the current year.

    my $d = NepaliDateTime::Date->new(2081, 6, 15);
    print $d->year_start();   # 2081-01-01

=cut

sub year_start {
    my ($self) = @_;
    return NepaliDateTime::Date->new($self->{year}, 1, 1);
}

=head2 year_end

    my $last = $d->year_end();

Returns the last day of Chaitra (month 12) of the current year.

    my $d = NepaliDateTime::Date->new(2081, 6, 15);
    print $d->year_end();   # 2081-12-31

=cut

sub year_end {
    my ($self) = @_;
    my $dim = $NepaliDateTime::Data::DAYS_IN_MONTH{$self->{year}}[12];
    return NepaliDateTime::Date->new($self->{year}, 12, $dim);
}

=head2 fiscal_year_start

    my $start = $d->fiscal_year_start();

Returns the start of the fiscal year this date falls in (1 Shrawan).

    my $d = NepaliDateTime::Date->new(2081, 6, 15);
    print $d->fiscal_year_start();   # 2081-04-01 (1 Shrawan 2081)

=cut

sub fiscal_year_start {
    my ($self) = @_;
    my ($fy_s, undef) = $self->fiscal_year();
    return NepaliDateTime::Date->new($fy_s, 4, 1);
}

=head2 fiscal_year_end

    my $end = $d->fiscal_year_end();

Returns the end of the fiscal year this date falls in (last day of Ashadh).

    my $d = NepaliDateTime::Date->new(2081, 6, 15);
    print $d->fiscal_year_end();   # 2082-03-32 (last day of Asar 2082)

=cut

sub fiscal_year_end {
    my ($self) = @_;
    my (undef, $fy_e) = $self->fiscal_year();
    my $dim = $NepaliDateTime::Data::DAYS_IN_MONTH{$fy_e}[3];
    return NepaliDateTime::Date->new($fy_e, 3, $dim);
}

=head2 age_from

    my $years = $d->age_from($birth_date);

Returns the age in complete years from C<$birth_date> to this date.

    my $age = NepaliDateTime::Date->today()->age_from($birth);

=cut

sub age_from {
    my ($self, $birth) = @_;
    croak "birth must be a NepaliDateTime::Date" unless ref $birth && $birth->isa('NepaliDateTime::Date');
    my $years = $self->{year} - $birth->{year};
    if ($self->{month} < $birth->{month} ||
        ($self->{month} == $birth->{month} && $self->{day} < $birth->{day})) {
        $years--;
    }
    return $years;
}

=head2 days_until

    my $days = $d->days_until($other);

Returns the number of days from this date to C<$other> (positive if C<$other>
is in the future).

    my $d     = NepaliDateTime::Date->new(2081, 1,  1);
    my $other = NepaliDateTime::Date->new(2081, 3, 15);
    print $d->days_until($other);   # 77

=cut

sub days_until {
    my ($self, $other) = @_;
    croak "argument must be a NepaliDateTime::Date" unless ref $other && $other->isa('NepaliDateTime::Date');
    return $other->toordinal() - $self->toordinal();
}

=head2 days_since

    my $days = $d->days_since($other);

Returns the number of days from C<$other> to this date.

    my $today = NepaliDateTime::Date->new(2081, 3, 15);
    my $past  = NepaliDateTime::Date->new(2081, 1,  1);
    print $today->days_since($past);   # 77

=cut

sub days_since {
    my ($self, $other) = @_;
    return -$self->days_until($other);
}

sub _check_weekday {
    my ($w) = @_;
    croak "weekday must be an integer in 0..6, got '@{[ defined $w ? $w : 'undef' ]}'"
        unless _is_int($w) && $w >= 0 && $w <= 6;
}

=head2 nth_weekday_of_month

    my $date = $d->nth_weekday_of_month($n, $weekday);

Returns the C<$n>-th occurrence (1-based) of C<$weekday> (0=Sun..6=Sat) in
the same year/month as this date.  Returns C<undef> if no such occurrence
exists (e.g. 5th Saturday in a short month).  Croaks if C<$n> is not a
positive integer or C<$weekday> is outside C<0..6>.

    my $first_sat  = $d->nth_weekday_of_month(1, 6);  # first Saturday
    my $second_sun = $d->nth_weekday_of_month(2, 0);  # second Sunday

=cut

sub nth_weekday_of_month {
    my ($self, $n, $weekday) = @_;
    croak "n must be a positive integer, got '@{[ defined $n ? $n : 'undef' ]}'"
        unless _is_int($n) && $n >= 1;
    _check_weekday($weekday);
    my $first = NepaliDateTime::Date->new($self->{year}, $self->{month}, 1);
    my $first_wday = $first->weekday();
    my $offset = ($weekday - $first_wday + 7) % 7;
    my $day = 1 + $offset + ($n - 1) * 7;
    my $dim = $NepaliDateTime::Data::DAYS_IN_MONTH{$self->{year}}[$self->{month}];
    return undef if $day > $dim;
    return NepaliDateTime::Date->new($self->{year}, $self->{month}, $day);
}

=head2 last_weekday_of_month

    my $date = $d->last_weekday_of_month($weekday);

Returns the last occurrence of C<$weekday> (0=Sun..6=Sat) in the current month.

    my $d = NepaliDateTime::Date->new(2081, 3, 15);
    my $last_sat = $d->last_weekday_of_month(6);   # 2081-03-29

=cut

sub last_weekday_of_month {
    my ($self, $weekday) = @_;
    _check_weekday($weekday);
    my $dim  = $NepaliDateTime::Data::DAYS_IN_MONTH{$self->{year}}[$self->{month}];
    my $last = NepaliDateTime::Date->new($self->{year}, $self->{month}, $dim);
    my $lw   = $last->weekday();
    my $offset = ($lw - $weekday + 7) % 7;
    return $last->add_days(-$offset);
}

=head2 next_weekday

    my $date = $d->next_weekday($weekday);

Returns the next occurrence of C<$weekday> (0=Sun..6=Sat) on or after this date.

    my $d = NepaliDateTime::Date->new(2081, 3, 15);   # Saturday
    my $next_sun = $d->next_weekday(0);               # 2081-03-16

=cut

sub next_weekday {
    my ($self, $weekday) = @_;
    _check_weekday($weekday);
    my $offset = ($weekday - $self->weekday() + 7) % 7;
    return $self->add_days($offset);
}

=head2 prev_weekday

    my $date = $d->prev_weekday($weekday);

Returns the previous occurrence of C<$weekday> (0=Sun..6=Sat) on or before
this date.

    my $d = NepaliDateTime::Date->new(2081, 3, 15);   # Saturday
    my $prev_sun = $d->prev_weekday(0);               # 2081-03-09

=cut

sub prev_weekday {
    my ($self, $weekday) = @_;
    _check_weekday($weekday);
    my $offset = ($self->weekday() - $weekday + 7) % 7;
    return $self->add_days(-$offset);
}

=head2 replace

    my $d2 = $d->replace(%fields);

Returns a new date with some fields replaced.  Valid keys: C<year>, C<month>,
C<day>.  Croaks on unknown keys.

    my $d2 = $d->replace(day => 1);

=cut

my %_VALID_DATE_REPLACE_KEYS = map { $_ => 1 } qw(year month day);

sub replace {
    my ($self, %args) = @_;
    for my $k (keys %args) {
        croak "replace(): unknown field '$k' (valid: year, month, day)"
            unless $_VALID_DATE_REPLACE_KEYS{$k};
    }
    my $y = $args{year}  // $self->{year};
    my $m = $args{month} // $self->{month};
    my $d = $args{day}   // $self->{day};
    return (ref $self)->new($y, $m, $d);
}

=head1 OVERLOADED OPERATORS

The following Perl operators are overloaded.  Mixed comparisons or
subtraction between a plain C<NepaliDateTime::Date> and a
L<NepaliDateTime::DateTime> croak on both sides.

    $d + 10         Add 10 days; returns a new date
    $d - 10         Subtract 10 days; returns a new date
    $d1 - $d2       Difference in days (integer)
    $d1 == $d2      Ordinal equality
    $d1 != $d2      Ordinal inequality
    $d1 <  $d2      Ordinal less-than
    $d1 <= $d2      Ordinal less-than-or-equal
    $d1 >  $d2      Ordinal greater-than
    $d1 >= $d2      Ordinal greater-than-or-equal
    $d1 <=> $d2     Ordinal three-way comparison
    "$d"            String (same as isoformat())

=cut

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

sub _op_add {
    my ($self, $other, $swap) = @_;
    croak "Can only add an integer (days) to NepaliDateTime::Date" unless _is_int($other);
    return $self->add_days($other);
}

sub _op_sub {
    my ($self, $other, $swap) = @_;
    if (ref $other && $other->isa('NepaliDateTime::DateTime')) {
        # Mixed date/datetime subtraction is not supported: silently
        # ignoring the datetime's time of day used to return a plausible
        # but unqualified day count (audit HIGH-2).
        croak "cannot subtract a NepaliDateTime::DateTime from a NepaliDateTime::Date";
    }
    if (ref $other && $other->isa('NepaliDateTime::Date')) {
        my $d = $self->toordinal() - $other->toordinal();
        return $swap ? -$d : $d;
    }
    # subtract integer days
    croak "Can only subtract an integer (days) or another NepaliDateTime::Date"
        unless _is_int($other);
    # "number - date" has no meaningful result (it used to return a nonsense
    # date); only "date - number" is supported.
    croak "unsupported operand for -: number - NepaliDateTime::Date" if $swap;
    return $self->add_days(-$other);
}

sub _check_cmp_operand {
    my ($self, $other) = @_;
    if (ref $other && $other->isa('NepaliDateTime::DateTime')) {
        croak "cannot compare a NepaliDateTime::Date with a NepaliDateTime::DateTime";
    }
    croak "can only compare NepaliDateTime::Date with another NepaliDateTime::Date"
        unless ref $other && $other->isa('NepaliDateTime::Date');
}

sub _op_cmp {
    my ($self, $other, $swap) = @_;
    _check_cmp_operand($self, $other);
    my $cmp = $self->toordinal() <=> $other->toordinal();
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

    my $str = $d->isoformat();

Returns the date as C<"YYYY-MM-DD"> in BS.

    my $d = NepaliDateTime::Date->new(2081, 3, 15);
    print $d->isoformat();   # 2081-03-15
    print "$d";              # same (string overloading)

=cut

sub isoformat {
    my ($self) = @_;
    return sprintf('%04d-%02d-%02d', $self->{year}, $self->{month}, $self->{day});
}

=head2 to_string

    my $str = $d->to_string();

Alias for C<isoformat()>.  Also used by string overloading (C<"$date">).

    print $d->to_string();   # 2081-03-15

=cut

sub to_string { $_[0]->isoformat() }

=head2 ctime

    my $str = $d->ctime();

Returns a C<ctime>-style string, e.g. C<"Sat Asa 15 00:00:00 2081">.

    my $d = NepaliDateTime::Date->new(2081, 3, 15);
    print $d->ctime();   # Sat Asa 15 00:00:00 2081

=cut

sub ctime {
    my ($self) = @_;
    return sprintf('%s %s %2d 00:00:00 %04d',
        $NepaliDateTime::Data::WDAY_ABBR[$self->weekday()],
        $NepaliDateTime::Data::MONTH_ABBR[$self->{month}],
        $self->{day},
        $self->{year},
    );
}

=head2 strftime

    my $str = $d->strftime($format);

Format using a C<strftime>-like format string.

Supported directives:

    %a   Abbreviated weekday name (Sun Mon Tue ...)
    %A   Full weekday name (Sunday Monday ...)
    %G   Full weekday name in Nepali
    %w   Weekday as integer (0=Sun .. 6=Sat)
    %d   Day of month, zero-padded (01-32)
    %D   Day of month in Devanagari numerals
    %b   Abbreviated month name (Bai Jes Asa ...)
    %B   Full month name (Baishakh Jestha Asar ...)
    %N   Month name in Nepali
    %m   Month number, zero-padded (01-12)
    %n   Month number in Devanagari
    %y   2-digit year.  Parsing is ambiguous for a 126-year range: a
         2-digit year yy is read as 2000+yy for yy <= 89 and 1900+yy for
         yy >= 90 (the Python nepali_datetime convention), so the
         strftime/strptime %y round-trip is only stable for BS
         1990-2089
    %Y   4-digit year
    %k   2-digit year in Devanagari
    %K   4-digit year in Devanagari
    %j   Day of year (001-366)
    %U   Week number (Sunday start)
    %H   Hour 00-23     (00 for date-only)
    %I   Hour 01-12     (12 for date-only)
    %p   AM/PM          (AM for date-only)
    %M   Minute 00-59   (00 for date-only)
    %S   Second 00-59   (00 for date-only)
    %f   Microseconds   (000000 for date-only)
    %z   UTC offset     (empty for date-only)
    %Z   Time zone name (empty for date-only)
    %%   Literal %

Example:

    my $d = NepaliDateTime::Date->new(2081, 3, 15);
    $d->strftime('%Y-%m-%d');          # "2081-03-15"
    $d->strftime('%A, %d %B %Y');      # "Saturday, 15 Asar 2081"
    $d->strftime('%K %N %D');          # "२०८१ असार १५"
    $d->strftime('%d/%m/%y');          # "15/03/81"

=cut

sub strftime {
    my ($self, $fmt) = @_;
    return _do_strftime($self, $fmt);
}

sub _to_np {
    my ($num_str) = @_;
    my $D = \@NepaliDateTime::Data::DIGIT_NP;
    my $r = $num_str;
    $r =~ s/(\d)/$D->[$1]/g;
    return $r;
}

# ---------------------------------------------------------------------------
# Cell helper for columnar (calendar) output.  The calendar is pure ASCII
# (the Devanagari calendar rendering was withdrawn in v0.04), so cells are
# measured in plain characters.
# ---------------------------------------------------------------------------

# _pad_cell($str, $width) – right-justified calendar cell: truncate $str
# to at most $width characters and left-pad with spaces so the cell
# occupies exactly $width columns.
sub _pad_cell {
    my ($str, $width) = @_;
    $str = substr($str, 0, $width) if length($str) > $width;
    my $pad = $width - length($str);
    return $pad > 0 ? (' ' x $pad) . $str : $str;
}

sub _do_strftime {
    my ($obj, $fmt) = @_;
    my $hour   = $obj->can('hour')        ? $obj->hour()        : 0;
    my $minute = $obj->can('minute')      ? $obj->minute()      : 0;
    my $second = $obj->can('second')      ? $obj->second()      : 0;
    my $usec   = $obj->can('microsecond') ? $obj->microsecond() : 0;

    my $result = '';
    my $i = 0;
    my $n = length($fmt);
    while ($i < $n) {
        my $ch = substr($fmt, $i, 1);
        $i++;
        if ($ch ne '%') { $result .= $ch; next; }
        last if $i >= $n;
        $ch = substr($fmt, $i, 1); $i++;
        if    ($ch eq '%') { $result .= '%'; }
        elsif ($ch eq 'a') { $result .= $NepaliDateTime::Data::WDAY_ABBR[$obj->weekday()]; }
        elsif ($ch eq 'A') { $result .= $NepaliDateTime::Data::WDAY_FULL[$obj->weekday()]; }
        elsif ($ch eq 'G') { $result .= $NepaliDateTime::Data::WDAY_NP[$obj->weekday()]; }
        elsif ($ch eq 'w') { $result .= $obj->weekday(); }
        elsif ($ch eq 'd') { $result .= sprintf('%02d', $obj->day()); }
        elsif ($ch eq 'D') { $result .= _to_np(sprintf('%02d', $obj->day())); }
        elsif ($ch eq 'b') { $result .= $NepaliDateTime::Data::MONTH_ABBR[$obj->month()]; }
        elsif ($ch eq 'B') { $result .= $NepaliDateTime::Data::MONTH_FULL[$obj->month()]; }
        elsif ($ch eq 'N') { $result .= $NepaliDateTime::Data::MONTH_NP[$obj->month()]; }
        elsif ($ch eq 'm') { $result .= sprintf('%02d', $obj->month()); }
        elsif ($ch eq 'n') { $result .= _to_np(sprintf('%02d', $obj->month())); }
        elsif ($ch eq 'y') { $result .= sprintf('%02d', $obj->year() % 100); }
        elsif ($ch eq 'Y') { $result .= sprintf('%04d', $obj->year()); }
        elsif ($ch eq 'k') { $result .= _to_np(sprintf('%02d', $obj->year() % 100)); }
        elsif ($ch eq 'K') { $result .= _to_np(sprintf('%d', $obj->year())); }
        elsif ($ch eq 'j') { $result .= sprintf('%03d', $obj->can('day_of_year') ? $obj->day_of_year() : 0); }
        elsif ($ch eq 'U') {
            my $woy = $obj->can('week_of_year') ? $obj->week_of_year() : 0;
            $result .= sprintf('%02d', $woy);
        }
        elsif ($ch eq 'H') { $result .= sprintf('%02d', $hour); }
        elsif ($ch eq 'h') { $result .= _to_np(sprintf('%02d', $hour)); }
        elsif ($ch eq 'I') { $result .= sprintf('%02d', $hour % 12 || 12); }
        elsif ($ch eq 'i') { $result .= _to_np(sprintf('%02d', $hour % 12 || 12)); }
        elsif ($ch eq 'p') { $result .= $hour < 12 ? 'AM' : 'PM'; }
        elsif ($ch eq 'M') { $result .= sprintf('%02d', $minute); }
        elsif ($ch eq 'l') { $result .= _to_np(sprintf('%02d', $minute)); }
        elsif ($ch eq 'S') { $result .= sprintf('%02d', $second); }
        elsif ($ch eq 's') { $result .= _to_np(sprintf('%02d', $second)); }
        elsif ($ch eq 'f') { $result .= sprintf('%06d', $usec); }
        elsif ($ch eq 'z') {
            # UTC offset of this object (+0545 for NST, +0000 for UTC);
            # empty for plain Date objects (like Python's date class)
            if ($obj->can('utcoffset_string')) {
                (my $o = $obj->utcoffset_string()) =~ s/://;
                $result .= $o;
            }
        }
        elsif ($ch eq 'Z') {
            # Zone name (NST or UTC); empty for plain Date objects
            $result .= $obj->can('tzname') ? $obj->tzname() : '';
        }
        else               { $result .= '%' . $ch; }
    }
    return $result;
}

=head2 strptime

    my $d = NepaliDateTime::Date->strptime($string, $format);

Parse a BS date string using a format string.  Returns a new
C<NepaliDateTime::Date>.  Supports the same directives as L</strftime>,
with these notes:

=over 4

=item *

Time directives (C<%H>, C<%I>, C<%M>, C<%S>, C<%p>, C<%f>) and zone
directives (C<%z>, C<%Z>) are matched and B<range-validated>, but a plain
Date has no time or zone, so only the date part is returned.  Impossible
values such as C<25:99> croak instead of being silently discarded.  Use
L<NepaliDateTime::DateTime/strptime> when you need the time and zone.

=item *

C<%z> accepts C<+HH:MM>, C<+HHMM>, or C<Z> (UTC), and only the two
supported offsets, C<+05:45> (NST) and C<+00:00>/C<Z> (UTC); any other
offset croaks.  C<%Z> accepts the literal zone names C<NST> and C<UTC>.
If both C<%z> and C<%Z> appear in the same format and disagree, C<strptime>
croaks.

=back

If the format does not contain a year directive, the year defaults to
the minimum supported year (1975), matching the Python C<nepali_datetime>
C<strptime> behaviour.

    my $d = NepaliDateTime::Date->strptime('2081-03-15', '%Y-%m-%d');
    my $d = NepaliDateTime::Date->strptime('15 Asar 2081', '%d %B %Y');
    my $d = NepaliDateTime::Date->strptime('2081/03/15', '%Y/%m/%d');
    my $d = NepaliDateTime::Date->strptime('Saturday 15 Asar', '%A %d %B');
        # year defaults to 1975

=cut

sub strptime {
    my ($class, $str, $fmt) = @_;
    my %p = _do_strptime($str, $fmt);
    # Python nepali_datetime defaults a missing year to 1975 (MINYEAR).
    my $y = $p{Y} // $NepaliDateTime::Data::MINYEAR;
    my $m = $p{m} // croak "strptime: month not found in '$str' with format '$fmt'";
    my $d = $p{d} // croak "strptime: day not found in '$str' with format '$fmt'";
    return $class->new($y, $m, $d);
}

sub _do_strptime {
    my ($str, $fmt) = @_;
    croak "strptime: input string is undefined" unless defined $str;
    croak "strptime: format string is undefined" unless defined $fmt;
    # Build a regex from the format
    my $regex = '';
    my $i = 0; my $n = length($fmt);
    while ($i < $n) {
        my $ch = substr($fmt, $i, 1); $i++;
        if ($ch ne '%') { $regex .= quotemeta($ch); next; }
        last if $i >= $n;
        $ch = substr($fmt, $i, 1); $i++;
        if    ($ch eq 'Y') { $regex .= '(?<Y>\d{4})'; }
        elsif ($ch eq 'y') { $regex .= '(?<y>\d{2})'; }
        elsif ($ch eq 'm') { $regex .= '(?<m>\d{1,2})'; }
        elsif ($ch eq 'd') { $regex .= '(?<d>\d{1,2})'; }
        elsif ($ch eq 'B') {
            my $pat = join('|', map { quotemeta($_) } @NepaliDateTime::Data::MONTH_FULL[1..12]);
            $regex .= "(?<B>$pat)";
        }
        elsif ($ch eq 'b') {
            my $pat = join('|', map { quotemeta($_) } @NepaliDateTime::Data::MONTH_ABBR[1..12]);
            $regex .= "(?<b>$pat)";
        }
        elsif ($ch eq 'N') {
            my $pat = join('|', map { quotemeta($_) } @NepaliDateTime::Data::MONTH_NP[1..12]);
            $regex .= "(?<N>$pat)";
        }
        elsif ($ch eq 'A') {
            my $pat = join('|', map { quotemeta($_) } @NepaliDateTime::Data::WDAY_FULL);
            $regex .= "(?<A>$pat)";
        }
        elsif ($ch eq 'a') {
            my $pat = join('|', map { quotemeta($_) } @NepaliDateTime::Data::WDAY_ABBR);
            $regex .= "(?<a>$pat)";
        }
        elsif ($ch eq 'H') { $regex .= '(?<H>\d{1,2})'; }
        elsif ($ch eq 'I') { $regex .= '(?<I>\d{1,2})'; }
        elsif ($ch eq 'M') { $regex .= '(?<M2>\d{1,2})'; }
        elsif ($ch eq 'S') { $regex .= '(?<S>\d{1,2})'; }
        elsif ($ch eq 'p') { $regex .= '(?<p>AM|PM|am|pm)'; }
        elsif ($ch eq 'f') { $regex .= '(?<f>\d{1,6})'; }
        elsif ($ch eq 'z') { $regex .= '(?<z>Z|[+-]\d{2}:?\d{2})'; }
        elsif ($ch eq 'Z') { $regex .= '(?<Z>NST|UTC)'; }
        elsif ($ch eq '%') { $regex .= '%'; }
        else               { $regex .= quotemeta('%') . quotemeta($ch); }
    }
    $str =~ /\A$regex\z/ or croak "strptime: '$str' does not match format '$fmt' (regex: $regex)";
    my %m;
    $m{Y}  = $+{Y}+0  if defined $+{Y};
    $m{y}  = do { my $y = $+{y}+0; $y <= 89 ? $y+2000 : $y+1900 } if defined $+{y};
    $m{Y} //= $m{y};
    $m{m}  = $+{m}+0  if defined $+{m};
    $m{d}  = $+{d}+0  if defined $+{d};
    if (defined $+{B}) {
        my %rev = map { $NepaliDateTime::Data::MONTH_FULL[$_] => $_ } 1..12;
        $m{m}  = $rev{$+{B}};
    }
    if (defined $+{b}) {
        my %rev = map { $NepaliDateTime::Data::MONTH_ABBR[$_] => $_ } 1..12;
        $m{m}  = $rev{$+{b}};
    }
    if (defined $+{N}) {
        my %rev = map { $NepaliDateTime::Data::MONTH_NP[$_] => $_ } 1..12;
        $m{m}  = $rev{$+{N}};
    }
    $m{H}  = $+{H}+0  if defined $+{H};
    $m{I}  = $+{I}+0  if defined $+{I};
    $m{M2} = $+{M2}+0 if defined $+{M2};
    $m{S}  = $+{S}+0  if defined $+{S};
    $m{p}  = $+{p}    if defined $+{p};
    $m{f}  = $+{f}    if defined $+{f};
    # Time fields are validated even when the caller only wants the date:
    # impossible times such as 25:99 used to be silently accepted and
    # discarded (audit MED-4).
    croak "strptime: hour out of range 0..23 in '$str'"
        if defined $m{H} && ($m{H} < 0 || $m{H} > 23);
    croak "strptime: minute out of range 0..59 in '$str'"
        if defined $m{M2} && ($m{M2} < 0 || $m{M2} > 59);
    croak "strptime: second out of range 0..59 in '$str'"
        if defined $m{S} && ($m{S} < 0 || $m{S} > 59);
    croak "strptime: 12-hour clock value out of range 1..12 in '$str'"
        if defined $m{I} && ($m{I} < 1 || $m{I} > 12);
    # Resolve 12-hour clock
    if (defined $m{I} && !defined $m{H}) {
        my $h = $m{I};
        if (defined $m{p} && uc($m{p}) eq 'PM') { $h += 12 unless $h == 12; }
        elsif (defined $m{p} && uc($m{p}) eq 'AM') { $h = 0 if $h == 12; }
        $m{H} = $h;
    }
    # Zone directives: validate both %Z (name) and %z (offset) and reject
    # contradictory combinations (e.g. "+05:45 UTC").
    my $zone_from_Z = $+{Z};
    my $zone_from_z;
    if (defined $+{z}) {
        # Copy before the match below: a new successful match clears %+.
        my $z = $+{z};
        if ($z eq 'Z') {
            $zone_from_z = 'UTC';
        } else {
            my ($sign, $zh, $zm) = $z =~ /\A([+-])(\d{2}):?(\d{2})\z/;
            my $is_utc = ($zh == 0 && $zm == 0);
            my $is_nst = ($sign eq '+' && $zh == 5 && $zm == 45);
            croak "strptime: unsupported UTC offset '$z' "
                . "(only +05:45 and +00:00 are supported)"
                unless $is_utc || $is_nst;
            $zone_from_z = $is_utc ? 'UTC' : 'NST';
        }
    }
    if (defined $zone_from_Z && defined $zone_from_z && $zone_from_Z ne $zone_from_z) {
        croak "strptime: conflicting time zone directives (%z gives $zone_from_z, %Z gives $zone_from_Z)";
    }
    $m{zone} = $zone_from_z // $zone_from_Z if defined($zone_from_z // $zone_from_Z);
    return %m;
}

=head2 format_devanagari

    my $str = $d->format_devanagari();

Returns a formatted date string entirely in Devanagari script:

    # For BS 2081-03-15:
    "२०८१ असार १५, शनिबार"

=cut

sub format_devanagari {
    my ($self) = @_;
    my $y  = _to_np(sprintf('%d', $self->{year}));
    my $m  = $NepaliDateTime::Data::MONTH_NP[$self->{month}];
    my $d  = _to_np(sprintf('%d', $self->{day}));
    my $wd = $NepaliDateTime::Data::WDAY_NP[$self->weekday()];
    return "$y $m $d, $wd";
}

=head2 format_nepali_date

    my $str = $d->format_nepali_date();

Returns the date as C<"DD Month YYYY"> in English month names.

    my $d = NepaliDateTime::Date->new(2081, 3, 15);
    print $d->format_nepali_date();   # "15 Asar 2081"

=cut

sub format_nepali_date {
    my ($self) = @_;
    return sprintf('%d %s %04d',
        $self->{day},
        $NepaliDateTime::Data::MONTH_FULL[$self->{month}],
        $self->{year});
}

# ---------------------------------------------------------------------------
# Calendar display
# ---------------------------------------------------------------------------

=head1 CALENDAR

=head2 print_calendar

    $d->print_calendar(%opts);

Prints a month calendar to STDOUT.

Options (key-value pairs):

    highlight  => 1       Highlight today.  ANSI colour codes are emitted
                          only when STDOUT is a terminal; when the output
                          is redirected or piped the calendar stays plain
                          ASCII (v0.05)
    width      => 4       Column width (default 4)

All cells (weekday names and day numbers) are right-justified to the same
width, so every column shares its right edge with the weekday name above
it, exactly like the Python C<nepali_datetime> calendar().  The calendar
is printed in English (romanised month names and ASCII digits).

B<The Devanagari calendar rendering was removed in v0.04.>  The columns of
a Devanagari calendar could not be aligned reliably: renderers advance
Devanagari text inconsistently (one column per codepoint, one per shaped
grapheme, or double width), so no cell layout lines up everywhere, and
zero-padding day numbers (०१, ३१) — the only renderer-independent variant —
was not the calendar our users wanted.  Rather than ship a calendar that
renders misaligned for part of the audience, the feature was withdrawn.
Passing any of the removed options — C<devanagari>, C<devanagari_width>,
C<zero_pad>, C<full_names> — now croaks with an explanatory message.
Devanagari output is unaffected everywhere else: L</format_devanagari>,
L</strftime> (the C<%K>, C<%N>, C<%D> directives), L</month_name_np> and
L</day_name_np> still format dates in Devanagari as before.

    $d->print_calendar();
    $d->print_calendar(width => 6);

Sample output:

              Mangsir 2083
     Sun  Mon  Tue  Wed  Thu  Fri  Sat
                   1    2    3    4    5
       6    7    8    9   10   11   12
      13   14   15   16   17   18   19
      20   21   22   23   24   25   26
      27   28   29

=cut

sub print_calendar {
    my ($self, %opts) = @_;

    # The Devanagari calendar rendering was withdrawn in v0.04 (its cell
    # alignment could not be made reliable across real-world renderers).
    # Fail loudly and explain, instead of silently printing an English
    # calendar for callers that explicitly asked for Devanagari.
    for my $removed (qw(devanagari devanagari_width zero_pad full_names)) {
        next unless exists $opts{$removed};
        croak "print_calendar(): the '$removed' option was removed in v0.04: "
            . "the Devanagari calendar rendering was withdrawn because its cell "
            . "alignment could not be guaranteed across renderers; "
            . "print_calendar() now prints an English calendar only. "
            . "See the Changes file for details";
    }

    my $width = $opts{width} // 4;

    my $year  = $self->{year};
    my $month = $self->{month};
    my $dim   = $NepaliDateTime::Data::DAYS_IN_MONTH{$year}[$month];

    # Header: centred over the 7-column grid.
    # total_w = 7 columns * (width + 1 separator) minus the last separator.
    my $header  = "$NepaliDateTime::Data::MONTH_FULL[$month] " . sprintf('%04d', $year);
    my $total_w = ($width + 1) * 7 - 1;
    my $lead = $total_w - length($header);
    $lead = 0 if $lead < 0;
    print "\n", ' ' x int($lead / 2), $header, "\n";

    # Weekday header row (Sun … Sat).  Cells are right-justified to the
    # same width as the day-number cells below, so each column shares its
    # right edge with the weekday name above it (this matches the Python
    # nepali_datetime calendar()).
    print join(' ', map { _pad_cell($_, $width) } @NepaliDateTime::Data::WDAY_ABBR), "\n";

    # First weekday of the month (0=Sun … 6=Sat).
    my $first_wday = NepaliDateTime::Date->new($year, $month, 1)->weekday();
    my $col = $first_wday;

    # Blank cells before day 1.  Each cell is $width columns wide, followed by
    # one space separator — exactly matching the day-number cell layout below.
    print ' ' x (($width + 1) * $first_wday);

    # Today (for optional ANSI highlighting).  Escape codes are only
    # emitted when STDOUT is a terminal: piping or redirecting the
    # calendar used to embed raw \e[1;31m sequences in the file.
    my $highlight = $opts{highlight} // 1;
    my $use_ansi  = $highlight && -t STDOUT;
    my $today = NepaliDateTime::Date->today();
    my $is_this_month = ($today->{year} == $year && $today->{month} == $month);

    for my $day (1 .. $dim) {
        my $cell = _pad_cell(sprintf('%d', $day), $width);
        if ($use_ansi && $is_this_month && $day == $today->{day}) {
            # ANSI bold red for today.  $cell is already padded to the cell
            # width; the escape codes themselves occupy no terminal columns.
            print "\033[1;31m$cell\033[0m";
        } else {
            print $cell;
        }
        $col++;
        if ($col % 7 == 0) {
            print "\n";
        } elsif ($day < $dim) {
            # Separator between cells; not after the month's last day
            # (avoids a trailing space on the final, partial row).
            print ' ';
        }
    }
    # End the last (possibly partial) row, then leave one blank line.
    print "\n" if $col % 7 != 0;
    print "\n";
}

=head2 print_year_calendar

    $d->print_year_calendar(%opts);

Prints calendars for all 12 months of the year, one month at a time,
in sequence from Baishakh (1) to Chaitra (12).  Accepts the same options
as L</print_calendar> (English calendar only since v0.04).

    $date->print_year_calendar();

=cut

sub print_year_calendar {
    my ($self, %opts) = @_;
    for my $m (1..12) {
        NepaliDateTime::Date->new($self->{year}, $m, 1)->print_calendar(%opts);
    }
}

# ---------------------------------------------------------------------------
# Utility / class-level functions
# ---------------------------------------------------------------------------

=head1 UTILITY FUNCTIONS

=head2 days_in_month_for

    my $dim = NepaliDateTime::Date->days_in_month_for($year, $month);
    my $dim = NepaliDateTime::Date::days_in_month_for($year, $month);

Returns the number of days in the given BS year/month.

    # Class method form:
    print NepaliDateTime::Date->days_in_month_for(2081, 2);   # 32 (Jestha 2081)
    # Also works as instance method (ignores arguments, uses own month):
    print NepaliDateTime::Date->new(2081, 3, 15)->days_in_month_for();

=cut

sub days_in_month_for {
    my ($class_or_year, $month_or_undef) = @_;
    my ($year, $month);
    if (ref $class_or_year) {
        # called as instance method
        return $class_or_year->days_in_month();
    } elsif (defined $class_or_year && $class_or_year !~ /\A[+-]?\d+\z/) {
        # called as a class method (possibly on a subclass such as
        # NepaliDateTime::DateTime): year/month are the next two arguments
        ($year, $month) = ($month_or_undef, $_[2]);
    } else {
        ($year, $month) = ($class_or_year, $month_or_undef);
    }
    croak "year is undefined" unless defined $year;
    croak "year $year out of range" unless _is_int($year) && exists $NepaliDateTime::Data::DAYS_IN_MONTH{$year};
    croak "month is undefined" unless defined $month;
    croak "month $month out of range" unless _is_int($month) && $month >= 1 && $month <= 12;
    return $NepaliDateTime::Data::DAYS_IN_MONTH{$year}[$month];
}

=head2 is_valid

    my $bool = NepaliDateTime::Date->is_valid($year, $month, $day);

Returns true (1) if C<($year, $month, $day)> is a valid BS date, or false (0)
otherwise.

    NepaliDateTime::Date->is_valid(2081, 3, 15);  # 1 (true)
    NepaliDateTime::Date->is_valid(2081, 3, 99);  # 0 (false - day out of range)
    NepaliDateTime::Date->is_valid(1900, 1,  1);  # 0 (false - year before 1975)

=cut

sub is_valid {
    my ($class, $year, $month, $day) = @_;
    return 0 unless _is_int($year) && _is_int($month) && _is_int($day);
    return 0 unless $year >= $NepaliDateTime::Data::MINYEAR && $year <= $NepaliDateTime::Data::MAXYEAR;
    return 0 unless $month >= 1 && $month <= 12;
    return 0 unless exists $NepaliDateTime::Data::DAYS_IN_MONTH{$year};
    my $dim = $NepaliDateTime::Data::DAYS_IN_MONTH{$year}[$month];
    return ($day >= 1 && $day <= $dim) ? 1 : 0;
}

=head2 clone

    my $d2 = $d->clone();

Returns a copy of this date object.

    my $d2 = $d->clone();
    # $d == $d2 is true (same date), but $d and $d2 are different Perl objects.

=cut

sub clone {
    my ($self) = @_;
    return (ref $self)->new($self->{year}, $self->{month}, $self->{day});
}

=head2 stringify

    my $str = $d->stringify();

Human-readable string (same as L</isoformat>).  Also invoked by C<"$date">.

    my $d = NepaliDateTime::Date->new(2081, 3, 15);
    print $d->stringify();   # 2081-03-15
    print "$d";              # same

=cut

sub stringify { $_[0]->isoformat() }

1;

=head1 SUPPORTED B.S. DATE RANGE

C<1975-01-01> (= AD C<1918-04-13>) to C<2100-12-30> (= AD C<2044-04-12>).

=head1 WEEKDAY CONVENTION

    0 = Sunday
    1 = Monday
    2 = Tuesday
    3 = Wednesday
    4 = Thursday
    5 = Friday
    6 = Saturday

This matches the Python C<nepali_datetime> convention (not Python's standard
C<datetime>, where Monday=0).

=head1 SEE ALSO

L<NepaliDateTime::DateTime>, L<NepaliDateTime>

=head1 AUTHOR

Dr Suman Khanal <suman81765@gmail.com>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Dr Suman Khanal.

This is free software, licensed under the MIT (X11) License.
The full text of the license can be found in the F<LICENSE> file included
with this distribution.

=cut
