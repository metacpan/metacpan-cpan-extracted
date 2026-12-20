[![Linux CI](https://github.com/sumanstats/NepaliDateTime/actions/workflows/ci-linux.yml/badge.svg)](https://github.com/sumanstats/NepaliDateTime/actions/workflows/ci-linux.yml)
[![macOS CI](https://github.com/sumanstats/NepaliDateTime/actions/workflows/ci-macos.yml/badge.svg)](https://github.com/sumanstats/NepaliDateTime/actions/workflows/ci-macos.yml)
[![Windows CI](https://github.com/sumanstats/NepaliDateTime/actions/workflows/ci-windows.yml/badge.svg)](https://github.com/sumanstats/NepaliDateTime/actions/workflows/ci-windows.yml)
[![CPAN version](https://img.shields.io/badge/CPAN-v0.07-blue.svg)](https://metacpan.org/dist/NepaliDateTime)

# NAME

NepaliDateTime - Bikram Sambat (B.S.) date and datetime for Perl

# VERSION

This document describes NepaliDateTime version 0.07.

# SYNOPSIS

    use NepaliDateTime::Date;
    use NepaliDateTime::DateTime;

    # Today in BS (Nepal Standard Time, UTC+05:45)
    my $today = NepaliDateTime::Date->today();
    print $today->isoformat(), "\n";             # e.g. 2083-09-04

    # Construct a BS date (2081-03-15 = 15 Asar 2081, Saturday)
    my $d = NepaliDateTime::Date->new(2081, 3, 15);
    print $d->day_name(),          "\n";         # Saturday
    print $d->month_name(),        "\n";         # Asar
    print $d->format_devanagari(), "\n";         # २०८१ असार १५, शनिबार

    # Convert BS <-> AD
    my ($y, $m, $dd) = $d->to_ad();              # (2024, 6, 29)
    my $bs = NepaliDateTime::Date->from_ad(2024, 7, 15);   # 2081-03-31

    # Arithmetic and intervals
    my $tomorrow = $d->add_days(1);
    my $delta    = $tomorrow - $d;               # 1 (days)

    # Nepal fiscal year (1 Shrawan to last day of Ashadh)
    printf "Fiscal year: %d/%d\n", $d->fiscal_year();      # 2080/2081

    # Month calendar
    $d->print_calendar();

    # Zone-aware datetimes (NST and UTC)
    my $now    = NepaliDateTime::DateTime->now();          # +05:45 (NST)
    my $utc    = NepaliDateTime::DateTime->utcnow();       # +00:00 (UTC)
    my $in_nst = $utc->clone()->set_time_zone('NST');      # same instant in NST

# DESCRIPTION

`NepaliDateTime` implements Bikram Sambat (B.S.) date and datetime handling
in pure Perl with zero non-core runtime dependencies.  Its API mirrors the
Python `nepali_datetime` library with bug fixes on top, and extends it with
zone-aware UTC/NST datetimes (borrowing ideas from Dave Rolsky's [DateTime](https://metacpan.org/pod/DateTime)
without depending on it), fiscal-year helpers, weekday searches, and
Devanagari formatting.

- **Supported B.S. range:** `1975-01-01` (AD `1918-04-13`) to `2100-12-30`
(AD `2044-04-12`).
- **Reference anchor:** AD `1918-04-13` = BS `1975-01-01`.
- **Time zones:** Nepal Standard Time (`NST`, `UTC+05:45`) and `UTC`
(`+00:00`).  [NepaliDateTime::DateTime](https://metacpan.org/pod/NepaliDateTime%3A%3ADateTime) objects are zone-aware:
`now()` returns NST, `utcnow()` returns the same instant labelled UTC,
`set_time_zone('NST'|'UTC')` converts in place preserving the instant, and
comparisons and subtraction across zones are instant-based.
- **Dependencies:** Pure Perl (5.30.0+) using only core modules ([Carp](https://metacpan.org/pod/Carp),
[POSIX](https://metacpan.org/pod/POSIX), [Scalar::Util](https://metacpan.org/pod/Scalar%3A%3AUtil), and [Time::HiRes](https://metacpan.org/pod/Time%3A%3AHiRes)).

# INSTALLATION

    cpanm NepaliDateTime
    # or
    cpan -T NepaliDateTime
    # or from a checkout of this distribution
    perl Makefile.PL && make && make test && make install

# USAGE AND EXAMPLES

## Creating BS Dates

    use NepaliDateTime::Date;

    my $d    = NepaliDateTime::Date->new(2081, 3, 15);     # year, month, day
    my $iso  = NepaliDateTime::Date->from_iso('2081-03-15');
    my $bs   = NepaliDateTime::Date->from_ad(2024, 6, 29); # Gregorian -> BS
    my $ord  = NepaliDateTime::Date->from_ordinal(38795);  # BS ordinal -> 2081-03-15
    my $from = NepaliDateTime::Date->from_timestamp(time());

    # Range limits and validation
    print NepaliDateTime::Date->min()->isoformat();        # 1975-01-01
    print NepaliDateTime::Date->max()->isoformat();        # 2100-12-30

    print NepaliDateTime::Date->is_valid(2081, 3, 15);     # 1
    print NepaliDateTime::Date->is_valid(2081, 3, 32);     # 0 (Asar 2081 has 31 days)
    print NepaliDateTime::Date->is_valid(2081, 4, 32);     # 1 (Shrawan 2081 has 32 days)

`new()` and `from_*()` croak on out-of-range, non-integer, or invalid dates
(including impossible Gregorian dates such as `2023-02-29` in `from_ad()`).

## Reading Date Attributes

    my $d = NepaliDateTime::Date->new(2081, 3, 15);

    print $d->year();             # 2081
    print $d->month();            # 3
    print $d->day();              # 15

    print $d->weekday();          # 6  (0=Sunday .. 6=Saturday)
    print $d->weekday_iso();      # 6  (ISO: 1=Monday .. 7=Sunday)

    print $d->day_name();         # Saturday
    print $d->day_name_abbr();    # Sat
    print $d->day_name_np();      # शनिबार

    print $d->month_name();       # Asar
    print $d->month_name_abbr();  # Asa
    print $d->month_name_np();    # असार

    print $d->days_in_month();    # 31 (BS months have 29 to 32 days)
    print $d->day_of_year();      # 78
    print $d->days_in_year();     # 366
    print $d->week_of_year();     # 12
    print $d->quarter();          # 1
    print $d->is_weekend();       # 1  (Saturday in Nepal)

    # Month and year boundaries
    print $d->month_start()->isoformat();   # 2081-03-01
    print $d->month_end()->isoformat();     # 2081-03-31
    print $d->year_start()->isoformat();    # 2081-01-01
    print $d->year_end()->isoformat();      # 2081-12-31

## Converting Between BS and AD

    # BS -> AD
    my $d = NepaliDateTime::Date->new(2081, 3, 15);
    my ($y, $m, $dd) = $d->to_ad();            # (2024, 6, 29)
    print $d->to_ad_string();                  # 2024-06-29
    print $d->toordinal();                     # 38795 (days since 1975-01-01)

    # AD -> BS
    my $bs = NepaliDateTime::Date->from_ad(2024, 7, 15);
    print $bs->isoformat();                    # 2081-03-31
    print $bs->strftime('%d %B %Y');           # 31 Asar 2081

## Date Arithmetic, Comparisons, and Ranges

    my $d = NepaliDateTime::Date->new(2081, 3, 15);

    print $d->add_days(10)->isoformat();        # 2081-03-25
    print $d->add_days(20)->isoformat();        # 2081-04-04 (rolls into Shrawan)
    print $d->add_months(2)->isoformat();       # 2081-05-15
    print $d->add_years(3)->isoformat();        # 2084-03-15
    print $d->replace(month => 5)->isoformat(); # 2081-05-15

    # Overloaded operators
    my $later = $d + 45;                        # 2081-04-29
    my $diff  = $later - $d;                    # 45 (days)
    print $d->days_until($later);               # 45
    print $later->days_since($d);               # 45
    print(($d == NepaliDateTime::Date->new(2081, 3, 15)) ? 'same' : 'different');

    # Sort with overloaded <=>
    my @sorted = sort { $a <=> $b } (
        NepaliDateTime::Date->new(2081, 5, 1),
        $d,
        NepaliDateTime::Date->new(2081, 1, 1),
    );
    # (2081-01-01, 2081-03-15, 2081-05-01)

    # Age in complete BS years
    my $birthday = NepaliDateTime::Date->new(2050, 9, 17);
    print $d->age_from($birthday);              # 30

    # Inclusive list of dates
    my @dates = NepaliDateTime::Date->date_range(
        NepaliDateTime::Date->new(2081, 3, 30),
        NepaliDateTime::Date->new(2081, 4, 2),
    );
    # 2081-03-30, 2081-03-31, 2081-04-01, 2081-04-02

## Nepal Fiscal Year (Shrawan-Ashadh)

    my $d = NepaliDateTime::Date->new(2081, 3, 15);  # Asar, near FY boundary

    printf "%d/%d\n", $d->fiscal_year();             # 2080/2081
    print $d->fiscal_quarter();                      # 4
    print $d->fiscal_year_start()->isoformat();      # 2080-04-01 (1 Shrawan 2080)
    print $d->fiscal_year_end()->isoformat();        # 2081-03-31 (31 Asar 2081)

## Weekday Searches

    my $d = NepaliDateTime::Date->new(2081, 3, 15);  # Saturday

    # $n-th weekday of the month (1-based; 0=Sun .. 6=Sat)
    print $d->nth_weekday_of_month(1, 0)->isoformat();  # 2081-03-02 (1st Sunday)
    print $d->nth_weekday_of_month(2, 6)->isoformat();  # 2081-03-08 (2nd Saturday)

    # Last occurrence of a weekday in the month
    print $d->last_weekday_of_month(6)->isoformat();    # 2081-03-29 (last Saturday)

    # Next / previous occurrence (the current day counts)
    print $d->next_weekday(0)->isoformat();             # 2081-03-16 (next Sunday)
    print $d->prev_weekday(0)->isoformat();             # 2081-03-09 (previous Sunday)

## Formatting and Parsing

    my $d = NepaliDateTime::Date->new(2081, 3, 15);

    print $d->isoformat();              # 2081-03-15
    print $d->ctime();                  # Sat Asa 15 00:00:00 2081
    print $d->format_nepali_date();     # 15 Asar 2081
    print $d->format_devanagari();      # २०८१ असार १५, शनिबार

    # strftime directives (English and Devanagari)
    $d->strftime('%Y-%m-%d');           # 2081-03-15
    $d->strftime('%A, %d %B %Y');       # Saturday, 15 Asar 2081
    $d->strftime('%a %d %b %y');        # Sat 15 Asa 81
    $d->strftime('%j');                 # 078 (day of year)
    $d->strftime('%U');                 # 12  (Sunday-start week number)
    $d->strftime('%K %N %D');           # २०८१ असार १५
    $d->strftime('%k-%n-%D');           # ८१-०३-१५
    $d->strftime('%G');                 # शनिबार

    # Parsing with strptime and from_iso
    my $p1 = NepaliDateTime::Date->strptime('15/03/2081', '%d/%m/%Y');
    my $p2 = NepaliDateTime::Date->strptime('Saturday, 15 Asar 2081', '%A, %d %B %Y');
    my $p3 = NepaliDateTime::Date->from_iso('2081-03-15');

See ["strftime" in NepaliDateTime::Date](https://metacpan.org/pod/NepaliDateTime%3A%3ADate#strftime) and ["strptime" in NepaliDateTime::Date](https://metacpan.org/pod/NepaliDateTime%3A%3ADate#strptime) for
the complete list of directives.

## Month and Year Calendars

    NepaliDateTime::Date->new(2083, 8, 1)->print_calendar(highlight => 0);

Output:

               Mangsir 2083
     Sun  Mon  Tue  Wed  Thu  Fri  Sat
                 1    2    3    4    5
       6    7    8    9   10   11   12
      13   14   15   16   17   18   19
      20   21   22   23   24   25   26
      27   28   29

Options: `highlight` (ANSI bold red for today, emitted only when STDOUT is a
terminal) and `width` (column width, default `4`).  Use
`$d->print_year_calendar()` to print all 12 months.  The calendar prints
in English only (Devanagari calendar options were removed in v0.04; Devanagari
formatting elsewhere is unaffected).

## Zone-Aware Datetimes and Time Intervals

    use NepaliDateTime::DateTime;

    my $dt = NepaliDateTime::DateTime->new(2081, 3, 15, 14, 30, 5);
    print $dt->isoformat();                  # 2081-03-15T14:30:05+05:45
    print $dt->date()->isoformat();          # 2081-03-15
    print $dt->time_string();                # 14:30:05
    print $dt->utcoffset_string();           # +05:45
    print $dt->tzname();                     # NST

    # From AD datetime or combine a BS date with time
    my $ad  = NepaliDateTime::DateTime->from_ad_datetime(2024, 6, 29, 14, 30, 0);
    my $dt2 = NepaliDateTime::DateTime->combine($d, 9, 15, 0);

    # Time arithmetic (preserves time zone)
    print $dt->add_hours(3)->isoformat();       # 2081-03-15T17:30:05+05:45
    print $dt->add_minutes(-90)->isoformat();   # 2081-03-15T13:00:05+05:45
    print $dt->add_seconds(0.25)->isoformat();  # 2081-03-15T14:30:05.250000+05:45

    # Instant-based interval difference (seconds, including microseconds)
    my $later = NepaliDateTime::DateTime->new(2081, 3, 15, 16, 0, 5);
    print $later - $dt;                         # 5400

    # Formatting, BS -> AD datetime, and parsing with ISO-8601 zones
    print $dt->strftime('%I:%M %p %Z');         # 02:30 PM NST
    print $dt->format_devanagari();             # २०८१ असार १५, शनिबार १४:३०:०५
    my ($y, $m, $dd, $h, $mi, $s, $us) = $dt->to_ad_datetime();
    my $p = NepaliDateTime::DateTime->strptime(
        '2081-03-15T14:30:00+05:45', '%Y-%m-%dT%H:%M:%S%z'
    );

## Time Zones (NST and UTC)

[NepaliDateTime::DateTime](https://metacpan.org/pod/NepaliDateTime%3A%3ADateTime) objects are zone-aware, modelled on Dave Rolsky's
[DateTime](https://metacpan.org/pod/DateTime) and Python's timezone-aware datetimes: the zone label always
matches the wall clock.

    my $t   = 1719249000;
    my $nst = NepaliDateTime::DateTime->from_timestamp($t);            # NST
    my $utc = NepaliDateTime::DateTime->from_timestamp($t, utc => 1);  # UTC

    print $nst->isoformat();   # 2081-03-10T22:55:00+05:45
    print $utc->isoformat();   # 2081-03-10T17:10:00+00:00

    # Same instant across zones: comparisons and subtraction are instant-based
    print(($nst == $utc) ? 'same instant' : 'different');   # same instant
    print $nst - $utc;                                      # 0

    # Zone introspection
    print $nst->time_zone();         # NST
    print $nst->utcoffset();         # 20700 (seconds)
    print $utc->is_utc();            # 1

    # Convert in place preserving the instant (DateTime's set_time_zone)
    my $conv = $utc->clone()->set_time_zone('NST');
    print $conv->isoformat();        # 2081-03-10T22:55:00+05:45
    print $conv->to_timestamp() == $t ? 'ok' : 'moved';     # ok

    # Re-label wall time without shifting the instant
    my $relabelled = $nst->replace(time_zone => 'UTC');
    print $relabelled->isoformat();  # 2081-03-10T22:55:00+00:00

    # %z / %Z in strftime and strptime (supports +05:45, +00:00, and Z)
    print $nst->strftime('%z %Z');   # +0545 NST
    print $utc->strftime('%z %Z');   # +0000 UTC
    my $z = NepaliDateTime::DateTime->strptime(
        '2081-03-10T17:10:00Z', '%Y-%m-%dT%H:%M:%S%z'
    );

## Utility Functions

    # Days in any BS month without constructing an object
    print NepaliDateTime::Date::days_in_month_for(2081, 3);   # 31
    print NepaliDateTime::Date::days_in_month_for(2081, 4);   # 32

# MODULES

- [NepaliDateTime::Date](https://metacpan.org/pod/NepaliDateTime%3A%3ADate) - Bikram Sambat date object (creation, accessors,
AD conversion, arithmetic, fiscal-year and weekday helpers, formatting,
parsing, and English calendar rendering).
- [NepaliDateTime::DateTime](https://metacpan.org/pod/NepaliDateTime%3A%3ADateTime) - Zone-aware Bikram Sambat datetime object
extending [NepaliDateTime::Date](https://metacpan.org/pod/NepaliDateTime%3A%3ADate) with hour, minute, second, microsecond,
NST/UTC conversions, and instant-based time-interval arithmetic.
- [NepaliDateTime::Data](https://metacpan.org/pod/NepaliDateTime%3A%3AData) - Internal calendar data and name tables (not
intended for direct use).

# TESTING

The distribution includes 202 test subtests across 8 test files, including an
exhaustive sweep over every BS date from 1975 to 2100 and POD syntax/link
verification:

    perl Makefile.PL && make && make test
    # or directly
    prove -Ilib t/*.t

# SUPPORT

Bugs and feature requests can be reported at the GitHub repository:
[https://github.com/sumanstats/NepaliDateTime](https://github.com/sumanstats/NepaliDateTime).

# SEE ALSO

[NepaliDateTime::Date](https://metacpan.org/pod/NepaliDateTime%3A%3ADate), [NepaliDateTime::DateTime](https://metacpan.org/pod/NepaliDateTime%3A%3ADateTime), [DateTime](https://metacpan.org/pod/DateTime)

# AUTHOR

Dr Suman Khanal <suman81765@gmail.com>

# COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Dr Suman Khanal.

This is free software, licensed under the MIT (X11) License.
The full text of the license can be found in the `LICENSE` file included
with this distribution.
